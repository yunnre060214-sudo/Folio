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
REVIEW_CLASS = "FolioUITests/FolioVisualReviewTests"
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


def compact_reference(phone, runtimes):
    """Prefer a small-screen hardware type supported by the selected runtime.

    simctl list devices omits models for which no simulator is preallocated. This
    only chooses a hardware definition; run_suite boots a new UUID, as usual.
    """
    match = next((runtime for runtime in runtimes if runtime["identifier"] == phone["runtime"]
                  and runtime.get("isAvailable", True)), None)
    if match is None:
        raise ValueError("Reference simulator runtime is no longer available")
    supported = {model["identifier"]: model for model in match.get("supportedDeviceTypes", [])}
    for model in ("iPhone-SE-3rd-generation", "iPhone-SE-2nd-generation", "iPhone-13-mini", "iPhone-12-mini"):
        key = "com.apple.CoreSimulator.SimDeviceType." + model
        if key in supported and supported[key].get("name", "").startswith("iPhone"):
            return {"deviceTypeIdentifier": key, "name": supported[key]["name"], "runtime": phone["runtime"]}
    if phone["name"] != "iPhone 17e":
        raise ValueError("No supported compact device; select iPhone 17e as the smaller fallback")
    return phone


def pixel_size(data):
    if len(data) < 45 or not data.startswith(PNG_HEADER) or not data.endswith(PNG_END):
        raise ValueError("Expected a complete PNG from XCTest.")
    size = struct.unpack_from(">II", data, 16)
    if min(size) <= 0:
        raise ValueError("Invalid PNG dimensions.")
    return size


def choose_states(suite, shard=None, boards=None):
    if suite == "legacy":
        if shard or boards:
            raise ValueError("--shard and --board require --suite figma")
        return json.loads((HERE / "states.json").read_text(encoding="utf-8"))
    states = json.loads((HERE / "boards.json").read_text(encoding="utf-8"))
    if shard and boards:
        raise ValueError("Choose --shard or --board, not both")
    if boards:
        if len(boards) != len(set(boards)) or not set(boards) <= states.keys():
            raise ValueError("Select unique known Figma board IDs, e.g. --board A1 --board H6")
        return {board: states[board] for board in boards}
    if shard:
        if not re.fullmatch(r"[1-9][0-9]*/[1-9][0-9]*", shard):
            raise ValueError("--shard must be one-based N/TOTAL, e.g. 1/4")
        current, total = map(int, shard.split("/"))
        if not 1 <= current <= total <= len(states):
            raise ValueError("Shard number must be within the number of shards")
        # Distribute remainder among the first shards (20/20/19/19 for 78 boards / 4).
        size, extra = divmod(len(states), total)
        start = (current - 1) * size + min(current - 1, extra)
        stop = start + size + (current <= extra)
        return dict(list(states.items())[start:stop])
    return states


def export_screenshots(raw, destination, states, allow_incomplete=False):
    manifest = json.loads((raw / "manifest.json").read_text(encoding="utf-8"))
    by_state = {}
    for test in manifest:
        for attachment in test["attachments"]:
            name = attachment.get("suggestedHumanReadableName", "")
            if not name.startswith(NAME_PREFIX) or attachment.get("isAssociatedWithFailure", False):
                continue
            # xcresulttool can append a suffix and extension to the human-readable name.
            slug = re.match(r"^([A-Za-z0-9-]+)", name[len(NAME_PREFIX):])
            slug = slug.group(1) if slug else ""
            if slug not in states or slug in by_state:
                raise ValueError(f"Unexpected or duplicate named screenshot: {name!r}")
            filename = attachment["exportedFileName"]
            source = raw / filename
            if Path(filename).name != filename or source.is_symlink():
                raise ValueError(f"Invalid exported attachment filename: {filename!r}")
            data = source.read_bytes()
            width, height = pixel_size(data)
            registration = states[slug] if isinstance(states[slug], dict) else {"description": states[slug]}
            by_state[slug] = (data, {
                **registration,
                "state": slug,
                "file": f"screenshots/{slug}.png",
                "width": width,
                "height": height,
                "sha256": hashlib.sha256(data).hexdigest(),
                "test_identifier": test.get("testIdentifier", test.get("testName")),
                "attachment_name": name,
                "figma_comparison": "not_performed",
            })

    missing = states.keys() - by_state.keys()
    if missing and not allow_incomplete:
        raise ValueError("Missing screenshot states: " + ", ".join(sorted(missing)))
    dimensions = {(entry[1]["width"], entry[1]["height"]) for entry in by_state.values()}
    if len(dimensions) > 1:
        raise ValueError(f"Mixed dimensions in a single simulator run: {sorted(dimensions)}")

    destination.mkdir()
    result = []
    for slug in states:
        if slug not in by_state:
            continue
        data, metadata = by_state[slug]
        (destination / f"{slug}.png").write_bytes(data)
        result.append(metadata)
    return result


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def capture_on_device(id_, appearance, out, derived, metadata, states, suite):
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
               "CODE_SIGNING_ALLOWED=NO"]
    env = {k: value for k, value in os.environ.items()
           if k not in ("TEST_RUNNER_FOLIO_VISUAL_QA", "TEST_RUNNER_FOLIO_VISUAL_REVIEW")}
    if suite == "figma":
        env["TEST_RUNNER_FOLIO_VISUAL_REVIEW"] = "1"
        command += [f"-only-testing:{REVIEW_CLASS}/test{board}" for board in states]
    else:
        env["TEST_RUNNER_FOLIO_VISUAL_QA"] = "1"
        command.append(f"-only-testing:{TEST_CLASS}")
    with (out / "xcodebuild.log").open("w", encoding="utf-8") as log:
        with subprocess.Popen(command, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, encoding="utf-8", errors="replace") as test:
            for line in test.stdout:
                log.write(line)
                print(line, end="", flush=True)
            status = test.wait()
    raw = out / "raw-attachments"
    screenshots = []
    try:
        raw.mkdir()
        run("xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle), "--output-path", str(raw))
        screenshots = export_screenshots(raw, out / "screenshots", states, allow_incomplete=bool(status))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        if not status:
            raise
        print(f"Could not export partial XCTest attachments: {error}", file=sys.stderr)
    for shot in screenshots:
        fixed = suite == "figma" and shot["state"] in ("A6", "H6")
        shot["effective_appearance"] = "dark" if fixed else appearance
        shot["appearance_source"] = "fixture_fixed_dark" if fixed else "simulator_system"
    missing = sorted(states.keys() - {shot["state"] for shot in screenshots})
    index = {**metadata, "suite": suite, "appearance": appearance, "simulator_udid": id_,
             "source": "XCUIScreen.main.screenshot", "result_bundle": bundle.name,
             "xctest_exit_code": status, "missing_states": missing, "screenshots": screenshots,
             "capture_complete": not (status or missing)}
    write_json(out / "index.json", index)
    print(f"Exported {len(screenshots)} XCTest captures to {out}", flush=True)
    if status or missing:
        raise ValueError(f"XCTest exited {status}; missing boards: {', '.join(missing)}. "
                         f"Inspect {out / 'xcodebuild.log'} and {bundle}.")


def run_suite(phones, appearances, out, states, suite, shard):
    # Fail early on tools and do not install/upgrade packages or SDKs as a side effect.
    if not shutil.which("xcodegen"):
        raise ValueError("Install XcodeGen, the same prerequisite as Scripts/build-ipa.sh.")
    xcode_version = run("xcodebuild", "-version", capture=True).strip()
    run("xcrun", "xcresulttool", "help", "export", "attachments", capture=True)
    source_commit = run("git", "rev-parse", "HEAD", capture=True).strip()
    source_changes = run("git", "status", "--short", capture=True).splitlines()
    out.mkdir(parents=True, exist_ok=False)
    run("xcodegen", "generate")
    summary, failures = [], []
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
                "--batteryState", "charged", "--batteryLevel", "100")
            for appearance in appearances:
                run_out = out / key / appearance
                try:
                    capture_on_device(id_, appearance, run_out, ROOT / "build" / "visual-qa", metadata, states, suite)
                except (ValueError, subprocess.CalledProcessError) as error:
                    # A bad light-mode assertion must keep the run red, but must not
                    # hide other regressions by silently skipping the dark-mode pass.
                    failures.append(f"{key} {appearance}: {error}")
                if (run_out / "index.json").is_file():
                    summary.append(str((run_out / "index.json").relative_to(out)))
        finally:
            # Only clean up the fresh simulator created by this invocation, never the selected reference device.
            subprocess.run(["xcrun", "simctl", "shutdown", id_], check=False)
            subprocess.run(["xcrun", "simctl", "delete", id_], check=False)
    write_json(out / "index.json", {"suite": suite, "shard": shard, "state_count_per_run": len(states),
                                   "states": list(states), "run_indexes": summary,
                                   "failures": failures, "figma_comparison": "not_performed"})
    if failures:
        raise ValueError("Failed visual captures: " + "; ".join(failures))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list-devices", action="store_true", help="List available reference iPhones")
    parser.add_argument("--device", action="append", help="Installed iPhone name or UDID, repeat for each size")
    parser.add_argument("--prefer-compact", action="store_true",
                        help="Use a supported SE/mini or the selected iPhone 17e if unavailable")
    parser.add_argument("--appearance", choices=["light", "dark", "both"], default="both")
    parser.add_argument("--output", type=Path, help="New output directory (must not already exist)")
    parser.add_argument("--suite", choices=["legacy", "figma"], default="legacy",
                        help="Legacy baseline checks or the 78 native Figma comparison states")
    parser.add_argument("--shard", help="Run one N/TOTAL shard of the Figma suite")
    parser.add_argument("--board", action="append", help="Run selected Figma board IDs (repeatable)")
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
        if args.prefer_compact:
            if len(selected) != 1:
                raise ValueError("Use exactly one runtime reference when selecting compact hardware")
            runtimes = json.loads(run("xcrun", "simctl", "list", "runtimes", "-j", capture=True))
            selected = [compact_reference(selected[0], runtimes["runtimes"])]
            print("Compact simulator selected:", selected[0]["name"], selected[0]["runtime"], flush=True)
        appearances = ["light", "dark"] if args.appearance == "both" else [args.appearance]
        states = choose_states(args.suite, args.shard, args.board)
        run_suite(selected, appearances, args.output.resolve(), states, args.suite, args.shard)
        return 0
    except (OSError, ValueError, KeyError, struct.error, subprocess.CalledProcessError) as error:
        print(f"Visual QA failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
