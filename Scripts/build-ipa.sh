#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodebuild >/dev/null; then
    echo "Building Folio requires macOS with Xcode." >&2
    exit 1
fi
if ! command -v xcodegen >/dev/null; then
    brew install xcodegen
fi

if [[ "${GITHUB_ACTIONS:-}" == true && -z "${DEVELOPER_DIR:-}" ]]; then
    DEVELOPER_DIR=$(python3 -c '
from pathlib import Path
import re
choices = []
for path in Path("/Applications").glob("Xcode_*.app"):
    match = re.fullmatch(r"Xcode_(\d+(?:\.\d+)*)\.app", path.name)
    if match:
        choices.append((tuple(map(int, match[1].split("."))), path))
if choices:
    print(max(choices)[1] / "Contents/Developer")
')
    if [[ -n "$DEVELOPER_DIR" ]]; then export DEVELOPER_DIR; else unset DEVELOPER_DIR; fi
fi
xcodebuild -version

version=$(tr -d '[:space:]' < VERSION)
# Simulator and unsigned device binaries must use the same version and build.
build_number=$(python3 - "$version" <<'PY_VERSION'
from pathlib import Path
import re, sys
project = Path("project.yml").read_text()
def setting(name):
    values = re.findall(r'^\s*' + name + r':\s*"([^"]+)"\s*$', project, re.M)
    if len(values) != 1:
        raise SystemExit("Missing or ambiguous build setting: " + name)
    return values[0]
if setting("MARKETING_VERSION") != sys.argv[1]:
    raise SystemExit("Update MARKETING_VERSION in project.yml to match VERSION")
print(setting("CURRENT_PROJECT_VERSION"))
PY_VERSION
)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build_number" =~ ^[0-9]+$ ]] || exit 1
python3 -B Scripts/design_fonts.py
xcodegen generate
if [[ "${1:-}" != --package-only && ( "${GITHUB_ACTIONS:-}" == true || "${1:-}" == --test || "${1:-}" == --test-only ) ]]; then
    simulator=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
candidates = []
for runtime, items in devices.items():
    match = re.search(r"\.iOS-(\d+(?:-\d+)*)(?:-|$)", runtime)
    if not match:
        continue
    version = tuple(map(int, match[1].split("-")))
    for phone in items:
        if phone.get("isAvailable", True) and phone["name"].startswith("iPhone"):
            candidates.append((version, phone["name"] == "iPhone 17", phone["state"] == "Booted", phone["udid"]))
if not candidates:
    sys.exit("An available iPhone simulator is required")
print(max(candidates)[-1])
')
    xcrun simctl boot "$simulator" 2>/dev/null || true
    xcodebuild -project Folio.xcodeproj -scheme Folio \
        -destination "id=$simulator" -destination-timeout 120 \
        -derivedDataPath "$PWD/build/simulator" \
        -parallel-testing-enabled NO -test-timeouts-enabled YES \
        -skip-testing:FolioUITests/FolioVisualBaselineTests -skip-testing:FolioUITests/FolioVisualReviewTests \
        CODE_SIGNING_ALLOWED=NO test
fi

# Simulator-only PR checks must never package or publish a release.
if [[ "${1:-}" == --test-only ]]; then exit 0; fi

xcodebuild -quiet -project Folio.xcodeproj -scheme Folio \
    -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$PWD/build/device" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" build

bundle="$PWD/build/device/Build/Products/Release-iphoneos/Folio.app"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p dist "$stage/Payload"
ditto "$bundle" "$stage/Payload/Folio.app"
ipa="$PWD/dist/Folio-$version.ipa"
rm -f "$ipa"
ditto -c -k --norsrc "$stage" "$ipa"
python3 Scripts/verify_ipa.py "$ipa" "$version" "$build_number"
