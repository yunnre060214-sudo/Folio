#!/usr/bin/env python3
"""Run the Folio visual tests on fresh iPhone simulators and export PNG evidence."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
NAME_PREFIX = "folio-vqa-"
TEST_CLASS = "FolioUITests/FolioVisualBaselineTests"
PNG_HEADER = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
PNG_END = b"\x00\x00\x00\x00IEND\xaeB\x60\x82"


def run(*args, capture=False):
    return subprocess.run(args, cwd=ROOT, check=True, text=True,
                          stdout=subprocess.PIPE if capture else None).stdout


def available_phones():
    targets = json.loads(run("xcrun", "simctl", "list", "devices", "available", "-j", capture=True))
    return [{**phone, "runtime": runtime}
            for runtime, phones in targets["devices"].items()
            if runtime.startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
            for phone in phones
            if phone.get("isAvailable", False) and phone["name"].startswith("iPhone")
            and phone.get("deviceTypeIdentifier")]


def select_devices(phones, selectors):
    selected = []
    for selector in selectors:
        matches = [phone for phone in phones
                   if selector in (phone["name"], phone["udid"])]
        if len(matches) != 1:
            raise ValueError(f"Expected one available iPhone for {selector!r}. "
                             "Use --list-devices and select an exact UDID.")
        phone = matches[0]
        if phone["udid"] in {device["udid"] for device in selected}:
            raise ValueError(f"Duplicate simulator model/runtime selection: {selector}")
        selected.append(phone)
    return selected


def pixel_size(data):
    if len(data) < 45 or not data.startswith(PNG_HEADER) or not data.endswith(PNG_END):
        raise ValueError("Expected a complete PNG from XCTest.")
    size = struct.unpack_from(">II", data, 16)
    if min(size) <= 0:
        raise ValueError("Invalid PNG dimensions.")
    return size


def export_screenshots(raw, destination, states):
    manifest = json.loads((raw / "manifest.json").read_text(encoding="utf-8"))
    by_state = {}
    for test in manifest:
        for attachment in test["attachments"]:
            name = attachment.get("suggestedHumanReadableName", "")
            if not name.startswith(NAME_PREFIX) or attachment.get("isAssociatedWithFailure", False):
                continue
            # xcresulttool can append a suffix and extension to the human-readable name.
            slug = re.match(r"^([a-z0-9-]+)", name[len(NAME_PREFIX):])
            slug = slug.group(1) if slug else ""
            if slug not in states or slug in by_state:
                raise ValueError(f"Unexpected or duplicate named screenshot: {name!r}")
            filename = attachment["exportedFileName"]
            source = raw / filename
            if Path(filename).name != filename or source.is_symlink():
                raise ValueError(f"Invalid exported attachment filename: {filename!r}")
            data = source.read_bytes()
            width, height = pixel_size(data)
            by_state[slug] = (data, {
                "state": slug,
                "description": states[slug],
                "file": f"screenshots/{slug}.png",
                "width": width,
                "height": height,
                "sha256": hashlib.sha256(data).hexdigest(),
                "test_identifier": test.get("testIdentifier", test.get("testName")),
                "attachment_name": name,
                "figma_comparison": "not_performed",
            })

    missing = states.keys() - by_state.keys()
    if missing:
        raise ValueError("Missing screenshot states: " + ", ".join(sorted(missing)))
    dimensions = {(entry[1]["width"], entry[1]["height"]) for entry in by_state.values()}
    if len(dimensions) != 1:
        raise ValueError(f"Mixed dimensions in a single simulator run: {sorted(dimensions)}")

    destination.mkdir()
    result = []
    for slug in states:
        data, metadata = by_state[slug]
        (destination / f"{slug}.png").write_bytes(data)
        result.append(metadata)
    return result


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def capture_on_device(id_, appearance, out, derived, metadata, states):
    run("xcrun", "simctl", "ui", id_, "appearance", appearance)
    observed = run("xcrun", "simctl", "ui", id_, "appearance", capture=True).strip().lower()
    if observed != appearance:
        raise ValueError(f"Expected simulator appearance {appearance!r}, got {observed!r}")

    out.mkdir(parents=True)
    bundle = out / "Folio.xcresult"
    command = ["xcodebuild", "test", "-project", "Folio.xcodeproj", "-scheme", "Folio",
               "-configuration", "Debug", "-destination", f"id={id_}", "-destination-timeout", "120",
               "-derivedDataPath", str(derived), "-resultBundlePath", str(bundle),
               "-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES",
               f"-only-testing:{TEST_CLASS}", "CODE_SIGNING_ALLOWED=NO"]
    env = {**os.environ, "TEST_RUNNER_FOLIO_VISUAL_QA": "1"}
    with (out / "xcodebuild.log").open("w", encoding="utf-8") as log:
        with subprocess.Popen(command, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, encoding="utf-8", errors="replace") as test:
            for line in test.stdout:
                log.write(line)
                print(line, end="", flush=True)
            status = test.wait()
    if status:
        raise ValueError(f"XCTest exited {status}, inspect {out / 'xcodebuild.log'} and {bundle}")

    raw = out / "raw-attachments"
    raw.mkdir()
    run("xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle), "--output-path", str(raw))
    screenshots = export_screenshots(raw, out / "screenshots", states)
    index = {**metadata, "appearance": appearance, "simulator_udid": id_, "source": "XCUIScreen.main.screenshot",
             "result_bundle": bundle.name, "screenshots": screenshots}
    write_json(out / "index.json", index)
    print(f"Exported {len(screenshots)} XCTest captures to {out}", flush=True)


def run_suite(phones, appearances, out, states):
    # Fail early on tools and do not install/upgrade packages or SDKs as a side effect.
    if not shutil.which("xcodegen"):
        raise ValueError("Install XcodeGen, the same prerequisite as Scripts/build-ipa.sh.")
    xcode_version = run("xcodebuild", "-version", capture=True).strip()
    run("xcrun", "xcresulttool", "help", "export", "attachments", capture=True)
    source_commit = run("git", "rev-parse", "HEAD", capture=True).strip()
    source_changes = run("git", "status", "--short", capture=True).splitlines()
    out.mkdir(parents=True, exist_ok=False)
    run("xcodegen", "generate")
    summary = []
    for phone in phones:
        model, runtime = phone["deviceTypeIdentifier"], phone["runtime"]
        key = f"{model.rsplit('.', 1)[-1]}-{runtime.rsplit('.', 1)[-1]}"
        metadata = {"device": phone["name"], "device_type": model, "runtime": runtime,
                    "xcode": xcode_version, "source_commit": source_commit, "source_changes": source_changes}
        id_ = run("xcrun", "simctl", "create", "FolioVisualQA", model, runtime, capture=True).strip()
        try:
            run("xcrun", "simctl", "bootstatus", id_, "-b")
            run("xcrun", "simctl", "status_bar", id_, "override", "--time", "9:41",
                "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
                "--cellularMode", "active", "--cellularBars", "4",
                "--batteryState", "unplugged", "--batteryLevel", "100")
            for appearance in appearances:
                run_out = out / key / appearance
                capture_on_device(id_, appearance, run_out, ROOT / "build" / "visual-qa", metadata, states)
                summary.append(str((run_out / "index.json").relative_to(out)))
        finally:
            # Only clean up the fresh simulator created by this invocation, never the selected reference device.
            subprocess.run(["xcrun", "simctl", "shutdown", id_], check=False)
            subprocess.run(["xcrun", "simctl", "delete", id_], check=False)
    write_json(out / "index.json", {"state_count_per_run": len(states), "run_indexes": summary,
                                   "figma_comparison": "not_performed"})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list-devices", action="store_true", help="List available reference iPhones")
    parser.add_argument("--device", action="append", help="Installed iPhone name or UDID, repeat for each size")
    parser.add_argument("--appearance", choices=["light", "dark", "both"], default="both")
    parser.add_argument("--output", type=Path, help="New output directory (must not already exist)")
    args = parser.parse_args()
    if not args.list_devices and (not args.device or args.output is None):
        parser.error("capture requires --device and --output")
    if sys.platform != "darwin":
        parser.error("iOS screenshots require macOS with Xcode and an iPhone simulator runtime")
    try:
        phones = available_phones()
        if args.list_devices:
            for phone in phones:
                print(f"{phone['name']} | {phone['runtime'].rsplit('.', 1)[-1]} | {phone['udid']}")
            return 0 if phones else 1
        selected = select_devices(phones, args.device)
        appearances = ["light", "dark"] if args.appearance == "both" else [args.appearance]
        states = json.loads((HERE / "states.json").read_text(encoding="utf-8"))
        run_suite(selected, appearances, args.output.resolve(), states)
        return 0
    except (OSError, ValueError, KeyError, struct.error, subprocess.CalledProcessError) as error:
        print(f"Visual QA failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
