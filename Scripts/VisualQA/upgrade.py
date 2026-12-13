#!/usr/bin/env python3
"""Cold-start Folio 2.9 and 3.0 over the same synthetic iOS Simulator data container."""
import argparse
import base64
from hashlib import sha256
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
from uuid import UUID, uuid4

ROOT = Path(__file__).resolve().parents[2]
PRIOR = ROOT / "build" / "prior"
OLD_COMMIT = "4a82fb35dea85baebdc5185a1bd1c51c9038f971"
BUNDLE = "io.github.yunnre060214.folio"
PHONE = "iPhone 17"
DEVICE_TYPE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
SEED_TITLE = "排版测试用书"
SEED_MARKS = (
    ("00000000-0000-0000-0000-000000000001", "bookmark", 0, "", ""),
    ("00000000-0000-0000-0000-000000000002", "bookmark", 7, "她合上书", ""),
    ("00000000-0000-0000-0000-000000000003", "note", 0, "窗外的雨停了", "旧笔记"),
)
REGULAR = ("library.json", "library-recovery.json", "appearance.json")
CONTINUITY_MARKER = "FolioCIUpgradeContinuity.bin"
MARKER_SIZE = 32
PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
IEND = b"\x00\x00\x00\x00IEND\xaeB\x60\x82"
OCR_ATTEMPTS = (("shelf-region", 55), ("full-frame", 65), ("shelf-region", 55), ("full-frame", 65))
OCR_BUDGET = 160
PID_LIST_TIMEOUTS = (30, 60, 90)

# Offline host-side Vision checks only if the expected synthetic title is on screen.
# It does not save, print, or upload recognized text.
OCR_SWIFT = r"""
import Foundation
import CoreGraphics
import Vision
import Darwin

guard CommandLine.arguments.count == 3,
      ["shelf-region", "full-frame"].contains(CommandLine.arguments[2]) else { exit(4) }
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["zh-Hans", "en-US"]
request.usesLanguageCorrection = true
request.usesCPUOnly = true
request.customWords = ["排版测试用书"]
if CommandLine.arguments[2] == "shelf-region" {
    // Left 64%, from 17% to 48% down. The genuine v2.9 row and both lines
    // of the v3 cover title were within this region on iPhone 17 (1206 × 2622).
    // Vision coordinates are normalized with a lower-left origin.
    // The framework sees only a region of interest; no pixels are rewritten.
    request.regionOfInterest = CGRect(x: 0, y: 0.52, width: 0.64, height: 0.31)
}
do {
    let image = VNImageRequestHandler(url: URL(fileURLWithPath: CommandLine.arguments[1]), options: [:])
    try image.perform([request])
    let expected = "排版测试用书"
    let simplified: (String) -> String = { value in
        value.replacingOccurrences(of: "測試", with: "测试")
            .replacingOccurrences(of: "書", with: "书")
            .filter { !$0.isWhitespace }
    }
    let best = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let candidates = (request.results ?? []).flatMap { $0.topCandidates(3).map(\.string) }
    exit((candidates.contains { simplified($0).contains(expected) } ||
          simplified(best.joined()).contains(expected)) ? 0 : 3)
} catch {
    fputs("Simulator screenshot recognition could not run.\n", stderr)
    exit(4)
}
"""


def require(condition, message):
    if not condition:
        raise ValueError(message)


def hosted_environment(environ, platform, root):
    required = {"GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted", "RUNNER_OS": "macOS"}
    require(platform == "darwin" and all(environ.get(k) == v for k, v in required.items()),
            "This command is only for GitHub-hosted macOS Actions runners, never a user Mac or self-hosted runner")
    require(Path(environ["GITHUB_WORKSPACE"]).resolve(strict=True) == root, "Wrong CI checkout directory")
    temp = Path(environ["RUNNER_TEMP"]).resolve(strict=True)
    require(temp.is_dir() and temp != root and temp != Path.home().resolve() and temp != Path("/"),
            "Expected a private GitHub runner temp directory")
    return temp


def contained(path, parent):
    parent = parent.resolve(strict=True)
    require(path.resolve().is_relative_to(parent) and path.resolve() != parent, "Path escaped its CI sandbox")
    return path


def command(*args, cwd=ROOT, env=None, capture=False, timeout=90):
    return subprocess.run(args, cwd=cwd, env=env, check=True, text=True, timeout=timeout,
                          stdout=subprocess.PIPE if capture else None).stdout


def simctl(devices, *args, capture=False, timeout=90, env=None):
    return command("xcrun", "simctl", "--set", str(devices), *args, capture=capture, timeout=timeout, env=env)


def choose_runtime(runtimes):
    prefix = "com.apple.CoreSimulator.SimRuntime.iOS-"
    viable = []
    for runtime in runtimes:
        identifier = runtime.get("identifier", "")
        if not identifier.startswith(prefix) or not runtime.get("isAvailable", False):
            continue
        version = runtime.get("version", "")
        if not re.fullmatch(r"\d+(?:\.\d+){1,3}", version):
            continue
        supported = runtime.get("supportedDeviceTypes", [])
        if supported and not any(device.get("identifier") == DEVICE_TYPE for device in supported):
            continue
        viable.append((tuple(int(part) for part in version.split(".")), identifier))
    require(viable, f"No usable iOS Simulator runtime for {PHONE}")
    return max(viable)[1]


def app_descriptor(app, expected_version):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == BUNDLE, "Built/installed application has a different bundle identifier")
    require(info.get("CFBundleShortVersionString") == expected_version, "Built/installed application has a different version")
    require("iPhoneSimulator" in info.get("CFBundleSupportedPlatforms", []), "The build is not an iOS Simulator app")
    name = info["CFBundleExecutable"]
    require(Path(name).name == name and name == "Folio", "Unexpected built executable name")
    executable = app / name
    require(executable.is_file() and not executable.is_symlink(), "Missing built executable")
    return {"bundle_id": BUNDLE, "version": expected_version, "build": info["CFBundleVersion"],
            "binary_sha256": sha256(executable.read_bytes()).hexdigest()}


def build(checkout, derived, config, version):
    command("xcodegen", "generate", cwd=checkout, timeout=300)
    command("xcodebuild", "-quiet", "build", "-project", "Folio.xcodeproj", "-scheme", "Folio",
            "-configuration", config, "-sdk", "iphonesimulator", "-destination", "generic/platform=iOS Simulator",
            "-derivedDataPath", str(derived), "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO",
            cwd=checkout, timeout=1_200)
    app = derived / "Build" / "Products" / f"{config}-iphonesimulator" / "Folio.app"
    return app, {**app_descriptor(app, version), "configuration": config}


def fixture_paths(root, font_bytes):
    require(root.is_dir() and not root.is_symlink(), "Synthetic fixture directory was not created")
    books = json.loads((root / "library.json").read_bytes())
    require(isinstance(books, list) and len(books) == 1, "Expected exactly one synthesized book")
    book = books[0]
    identifier = book["id"]
    require(str(UUID(identifier)).upper() == identifier, "Synthetic book ID is not a canonical UUID")
    require(book["title"] == SEED_TITLE and book["format"] == "txt" and book["position"] == 0,
            "Fixture unexpectedly does not match the frozen old app's generated title and reading state")
    marks = tuple((m["id"], m["kind"], m["offset"], m["quote"], m["note"]) for m in book["marks"])
    require(marks == SEED_MARKS, "Old binary failed to seed the two expected bookmarks and note")
    require(json.loads((root / "library-recovery.json").read_bytes()) == books, "Old backup index disagrees with inventory")
    require(json.loads((root / "appearance.json").read_bytes()) == {"interface": "system", "reading": "appearance"},
            "Old app did not generate its expected initial appearance values")

    document = f"Books/{identifier}.json"
    contents = json.loads((root / document).read_bytes())
    require(contents["text"] == "窗外的雨停了。她合上书，又翻开了下一页。\n" * 100, "Unexpected fixture body")
    require(contents["chapters"] == [
        {"start": 0, "bodyStart": 0, "number": "", "title": "试读章节", "opensPage": False}
    ], "Unexpected fixture chapter data")
    require(len(contents["text"].encode("utf-16-le")) // 2 == book["length"], "Invalid legacy UTF-16 length")
    fonts = list((root / "Fonts").glob("*.ttf"))
    require(len(fonts) == 1 and not fonts[0].is_symlink(), "Expected exactly one local synthetic font")
    require(str(UUID(fonts[0].stem)).upper() == fonts[0].stem, "The old app did not name the imported font")
    require(fonts[0].read_bytes() == font_bytes, "Old importer did not retain the exact font bytes")
    return set(REGULAR) | {document, f"Fonts/{fonts[0].name}"}


def read_inventory(root, expected_paths, *, allow_test_input=False):
    require(root.is_dir() and not root.is_symlink(), "Missing app library")
    observed = set()
    contents = {}
    for path in root.rglob("*"):
        require(not path.is_symlink(), "Unexpected symbolic link in the app's data")
        if path.is_dir():
            continue
        rel = path.relative_to(root).as_posix()
        if allow_test_input and rel == "qa-font.ttf":
            continue  # This is the debug route's transient input, not user library data.
        require(rel in expected_paths, f"Unexpected file in generated dataset: {rel}")
        require(path.is_file() and 0 < path.stat().st_size <= 2_000_000, "Invalid generated fixture file size")
        observed.add(rel)
        contents[rel] = path.read_bytes()
    require(observed == expected_paths, "Missing one or more generated data files")
    return contents


def copy_into_empty_library(destination, contents, container):
    contained(destination, container)
    require(not destination.exists() and not destination.is_symlink(),
            "Refusing to replace an existing standard application library")
    destination.mkdir(parents=True, exist_ok=False)
    for rel, data in sorted(contents.items()):
        target = contained(destination / rel, destination)
        target.parent.mkdir(parents=True, exist_ok=True)
        with target.open("xb") as file:
            file.write(data)


def compare_inventory(expected, actual, stage):
    require(expected.keys() == actual.keys(), f"{stage}: data files were added or removed")
    mismatch = [path for path in expected if expected[path] != actual[path]]
    require(not mismatch, f"{stage}: changed seeded file(s): {', '.join(mismatch)}")


def application_support(data, device_root):
    contained(data, device_root)
    require(data.is_dir() and not data.is_symlink(), "Invalid simulator data container")
    support = data
    for part in ("Library", "Application Support"):
        support /= part
        require(support.is_dir() and not support.is_symlink(), "Invalid simulator Application Support directory")
    return contained(support, data)


def create_continuity_marker(data, device_root):
    # Solely called in the old app's already-seeded private CI container, before install.
    path = application_support(data, device_root) / CONTINUITY_MARKER
    require(not path.is_symlink(), "Invalid legacy continuity marker path")
    token = os.urandom(MARKER_SIZE)
    with path.open("xb") as file:
        file.write(token)
    return token


def verify_continuity(data, device_root, expected, token, stage):
    support = application_support(data, device_root)
    path = support / CONTINUITY_MARKER
    require(path.is_file() and not path.is_symlink(), f"{stage}: missing or invalid continuity marker")
    require(path.stat().st_size == MARKER_SIZE and path.read_bytes() == token,
            f"{stage}: continuity marker changed")
    actual = read_inventory(support / "Folio", set(expected))
    compare_inventory(expected, actual, stage)
    return {"stage": stage, "marker_verified": True, "validated_file_count": len(actual)}


def manifest(data):
    return [{"file": path, "bytes": len(value), "sha256": sha256(value).hexdigest()}
            for path, value in sorted(data.items())]


def png_size(data):
    require(len(data) > 45 and data.startswith(PNG) and data.endswith(IEND), "Incomplete simulator PNG")
    width, height = struct.unpack_from(">II", data, 16)
    require(width >= 300 and height > width, "Unexpected portrait simulator screenshot size")
    return width, height


def get_container(devices, udid, kind):
    path = Path(simctl(devices, "get_app_container", udid, BUNDLE, kind, capture=True).strip())
    return contained(path.resolve(strict=True), devices / udid)


def launch(devices, udid, args=(), font_bytes=None):
    # Never leak reserved launch variables into the normal entry point.
    env = {key: value for key, value in os.environ.items() if not key.startswith("SIMCTL_CHILD_")}
    if font_bytes is not None:
        env["SIMCTL_CHILD_FOLIO_QA_FACE"] = base64.b64encode(font_bytes).decode("ascii")
    line = simctl(devices, "launch", udid, BUNDLE, *args, capture=True, env=env).strip()
    match = re.fullmatch(re.escape(BUNDLE) + r":\s*(\d+)", line.splitlines()[-1] if line else "")
    require(match and int(match[1]) > 0, "simctl did not return a valid Folio process ID")
    return int(match[1])


def assert_running(devices, udid, pid, *, deadline=None):
    # Recover only a transport timeout on this read-only process listing. A successful
    # listing that disproves the PID/bundle match is conclusive, not a retry candidate.
    last_timeout = None
    for attempt, timeout in enumerate(PID_LIST_TIMEOUTS, 1):
        if deadline is not None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                if last_timeout is not None:
                    raise last_timeout
                raise TimeoutError("No time remains to verify the Folio process")
            timeout = min(timeout, remaining)
        try:
            listing = simctl(devices, "spawn", udid, "launchctl", "list", capture=True, timeout=timeout)
        except subprocess.TimeoutExpired as error:
            if attempt == len(PID_LIST_TIMEOUTS):
                raise
            last_timeout = error
            continue
        label = re.compile(r"UIKitApplication:" + re.escape(BUNDLE) + r"(?:\[[^]]+\])*$")
        require(any(len(cols := line.split()) == 3 and cols[0] == str(pid) and label.fullmatch(cols[-1])
                    for line in listing.splitlines()), "The expected Folio application process is not running")
        return


def wait_for_seed(root, font, devices, udid, pid):
    error = None
    for _ in range(40):
        assert_running(devices, udid, pid)
        try:
            return fixture_paths(root, font)
        except (OSError, ValueError, KeyError) as reason:
            error = reason
            time.sleep(0.5)
    raise ValueError(f"Timed out waiting for the frozen old binary to create its generated data: {error}")


def screenshot(devices, udid, pid, destination, vision, log=print):
    # A title found on a successful call is mandatory. Retry genuine captures
    # instead of treating slow runner-side Vision startup as an app failure.
    pending = destination.with_suffix(".pending.png")
    deadline = time.monotonic() + OCR_BUDGET
    timeouts = 0
    tried = 0
    try:
        for attempt, (mode, per_attempt_timeout) in enumerate(OCR_ATTEMPTS, 1):
            if deadline - time.monotonic() < 1:
                break
            assert_running(devices, udid, pid, deadline=deadline)
            remaining = deadline - time.monotonic()
            if remaining < 1:
                break
            if pending.exists():
                pending.unlink()
            simctl(devices, "io", udid, "screenshot", "--type=png", str(pending), timeout=min(20, remaining))
            data = pending.read_bytes()
            width, height = png_size(data)
            remaining = deadline - time.monotonic()
            if remaining < 1:
                break
            tried = attempt
            try:
                result = subprocess.run([str(vision), str(pending), mode], cwd=ROOT,
                                        timeout=min(per_attempt_timeout, remaining), check=False)
            except subprocess.TimeoutExpired:
                timeouts += 1
                log(f"{destination.name}: Vision timed out on {mode}, attempt {attempt}/{len(OCR_ATTEMPTS)}.")
            else:
                if result.returncode == 0:
                    assert_running(devices, udid, pid)
                    require(pending.read_bytes() == data, "The original simulator PNG changed during recognition")
                    pending.rename(destination)
                    return {"file": destination.name, "sha256": sha256(data).hexdigest(),
                            "width": width, "height": height, "source": "simctl io screenshot",
                            "synthetic_title_present": True, "ocr_mode": mode,
                            "ocr_attempts": tried, "ocr_timeouts": timeouts}
                require(result.returncode == 3, "macOS Vision failed to check the screenshot")
            pause = min(1, deadline - time.monotonic())
            if attempt < len(OCR_ATTEMPTS) and pause > 0:
                time.sleep(pause)
        raise ValueError(
            f"{destination.name}: no verified screenshot showed the seeded title on the normal shelf "
            f"({tried} Vision attempts, {timeouts} timeouts)"
        )
    finally:
        if pending.exists():
            pending.unlink()


def run_upgrade(output, temp, prior, old_commit, candidate_commit):
    def log(message):
        print(message, flush=True)
        with (output / "upgrade.log").open("a", encoding="utf-8") as file:
            file.write(message + "\n")

    xcode = command("xcodebuild", "-version", capture=True).strip()
    with TemporaryDirectory(prefix="folio-sim-upgrade-", dir=temp) as tmp:
        work = Path(tmp)
        log("Building the pinned prior Debug and candidate Release simulator applications.")
        old_app, old = build(prior, work / "prior-build", "Debug", "2.9.0")
        new_app, new = build(ROOT, work / "candidate-build", "Release", "3.0.0")
        require(str(old["build"]) == "5", "The pinned v2.9.0 source checkout should produce simulator build 5")
        require(old["binary_sha256"] != new["binary_sha256"], "The two compiled apps cannot have the same executable")
        vision_src, vision = work / "VerifyShelf.swift", work / "VerifyShelf"
        vision_src.write_text(OCR_SWIFT, encoding="utf-8")
        command("xcrun", "--sdk", "macosx", "swiftc", str(vision_src), "-o", str(vision), timeout=180)

        devices = work / "devices"
        devices.mkdir()
        runtime = choose_runtime(json.loads(simctl(devices, "list", "runtimes", "-j", capture=True))["runtimes"])
        udid = simctl(devices, "create", "FolioDisposableUpgrade", DEVICE_TYPE, runtime, capture=True).strip()
        require(str(UUID(udid)).upper() == udid, "simctl did not create an isolated UUID simulator")
        try:
            simctl(devices, "bootstatus", udid, "-b", timeout=300)
            simctl(devices, "ui", udid, "appearance", "light")
            simctl(devices, "status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi",
                   "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
                   "--batteryState", "charged", "--batteryLevel", "100")
            simctl(devices, "install", udid, str(old_app), timeout=150)
            require(app_descriptor(get_container(devices, udid, "app"), "2.9.0")["binary_sha256"] == old["binary_sha256"],
                    "Simulator did not install the compiled legacy binary")
            device_root = devices / udid
            data = get_container(devices, udid, "data")
            standard = data / "Library" / "Application Support" / "Folio"
            require(not standard.exists() and not standard.is_symlink(), "Fresh simulator unexpectedly already has Folio data")
            session = str(uuid4()).upper()
            source = contained(data / "tmp" / ("Folio-UI-" + session), data)
            font = (prior / "Tests" / "Fixtures" / "FolioQATest.ttf").read_bytes()

            log("Starting the original v2.9.0 binary once through its UUID-isolated fixture route.")
            pid = launch(devices, udid, ("-folio-test-reader", "-folio-test-session", session,
                                        "-folio-test-marks", "-folio-test-font-alias"), font)
            paths = wait_for_seed(source, font, devices, udid, pid)
            simctl(devices, "terminate", udid, BUNDLE)
            expected = read_inventory(source, paths, allow_test_input=True)
            copy_into_empty_library(standard, expected, data)
            compare_inventory(expected, read_inventory(standard, paths), "fixture copy")

            log("Taking a genuine screenshot of the original application through its normal entry point.")
            pid = launch(devices, udid)
            shots = [screenshot(devices, udid, pid, output / "v2.9.0-before.png", vision, log=log)]
            simctl(devices, "terminate", udid, BUNDLE)
            compare_inventory(expected, read_inventory(standard, paths), "normal v2.9.0 launch")

            token = create_continuity_marker(data, device_root)
            log("Replacing the installed app without uninstalling or reseeding the data container.")
            simctl(devices, "install", udid, str(new_app), timeout=180)
            installed_data = get_container(devices, udid, "data")
            require(app_descriptor(get_container(devices, udid, "app"), "3.0.0")["binary_sha256"] == new["binary_sha256"],
                    "Simulator did not install the compiled candidate binary")
            relocated = installed_data != data
            checkpoint = verify_continuity(installed_data, device_root, expected, token, "after install, before launch")
            checks = [{**checkpoint, "container_relocated_from_prior": relocated}]
            log("Verified the one-time continuity marker and five byte-identical files before launch; "
                f"application container relocated: {str(relocated).lower()}.")

            for iteration in (1, 2):
                log(f"Testing candidate normal cold launch {iteration}.")
                pid = launch(devices, udid)
                shots.append(screenshot(devices, udid, pid, output / f"v3.0.0-launch-{iteration}.png", vision, log=log))
                simctl(devices, "terminate", udid, BUNDLE)
                current_data = get_container(devices, udid, "data")
                checkpoint = verify_continuity(current_data, device_root, expected, token,
                                               f"after candidate cold launch {iteration}")
                checks.append({**checkpoint, "container_relocated_from_prior": current_data != data,
                               "container_relocated_from_install": current_data != installed_data})

            require(len({(shot["width"], shot["height"]) for shot in shots}) == 1, "Simulator screenshot dimensions changed")
            result = {
                "passed": True, "operation": "in-place simctl install, no uninstall",
                "device": PHONE, "runtime": runtime, "xcode": xcode,
                "prior": {**old, "commit": old_commit, "provenance": "Debug simulator build from pinned source",
                          "published_ipa_used": False},
                "candidate": {**new, "commit": candidate_commit},
                "source": "synthetic library bytes written by the unmodified v2.9.0 source-built simulator app (build 5)",
                "container_continuity": {
                    "relocated_during_install": relocated, "marker_bytes": MARKER_SIZE,
                    "marker_sha256": sha256(token).hexdigest(), "marker_replayed": False, "checkpoints": checks,
                },
                "screenshots": shots, "validated_byte_identical_files": manifest(expected),
                "data_checks": ["before and after original normal launch", "after in-place install",
                                "after each of two candidate normal cold launches"],
                "scope": "One local TXT, source at zero, a chapter, two bookmarks, a note, appearance and an imported font. "
                         "No real accounts, personal files, user device, original import files, or physical iPhone were used.",
            }
            log("Verified the continuity marker and all five legacy data files are byte-identical, "
                "and the shelf title was visible at all three launches.")
        finally:
            # These commands cannot see devices outside the freshly allocated --set.
            for action in ("shutdown", "delete"):
                try:
                    simctl(devices, action, udid, timeout=40)
                except (OSError, subprocess.SubprocessError) as error:
                    log(f"Disposable simulator cleanup reported: {type(error).__name__}.")

    # After simulator cleanup no further log writes can invalidate the evidence manifest.
    evidence_names = [shot["file"] for shot in shots] + ["upgrade.log"]
    result["evidence_files"] = manifest({name: (output / name).read_bytes() for name in evidence_names})
    (output / "index.json").write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path("build/upgrade-evidence"),
                        help="New evidence directory under the current checkout's build/")
    args = parser.parse_args()
    try:
        temp = hosted_environment(os.environ, sys.platform, ROOT)
        require(shutil.which("xcodegen") is not None, "xcodegen must be installed by the CI job")
        prior = PRIOR.resolve(strict=True)
        require(prior == PRIOR and Path(command("git", "rev-parse", "--show-toplevel", cwd=prior,
                                               capture=True).strip()).resolve() == prior,
                "Prior build must come from a separate isolated checkout at build/prior")
        old_commit = command("git", "rev-parse", "HEAD", cwd=prior, capture=True).strip()
        require(old_commit == OLD_COMMIT, "Prior checkout does not match the frozen v2.9.0 commit")
        require(not command("git", "status", "--porcelain", "--untracked-files=no", cwd=prior, capture=True).strip(),
                "Prior checkout contains modifications to tracked files")
        candidate_commit = command("git", "rev-parse", "HEAD", capture=True).strip()
        output = contained(ROOT / args.output, ROOT / "build").resolve()
        require(not output.is_relative_to(prior), "Cannot write evidence inside the prior checkout")
        output.mkdir(parents=True, exist_ok=False)
        run_upgrade(output, temp, prior, old_commit, candidate_commit)
    except (KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"Folio upgrade QA failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
