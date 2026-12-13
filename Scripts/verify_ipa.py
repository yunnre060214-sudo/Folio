from pathlib import Path
import plistlib
import struct
import sys
import zipfile
from hashlib import sha256

from design_fonts import ASSETS


def require(condition, message):
    if not condition:
        raise SystemExit(message)


ipa, version, build = sys.argv[1:]
base = "Payload/Folio.app/"
with zipfile.ZipFile(ipa) as archive:
    require(archive.testzip() is None, "IPA ZIP checksum failed")
    info = plistlib.loads(archive.read(base + "Info.plist"))
    require(info["CFBundleIdentifier"] == "io.github.yunnre060214.folio", "Bundle ID changed")
    require(info["CFBundleShortVersionString"] == version, "Version does not match")
    require(info["CFBundleVersion"] == build, "Build number does not match")
    require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "IPA must target an iPhone")
    require(info.get("MinimumOSVersion") == "17.0", "The IPA must support iOS 17.0")
    require(info.get("CADisableMinimumFrameDurationOnPhone") is True, "High refresh rate is not enabled")
    require(base + "Assets.car" in archive.namelist(), "App icon assets are missing")
    notes = Path(__file__).resolve().parents[1].joinpath("RELEASE_NOTES.md").read_bytes()
    require(archive.read(base + "RELEASE_NOTES.md") == notes,
            "App and published release notes must come from the same file")
    require(notes.decode("utf-8").splitlines()[0] == f"## Folio {version}", "Release notes version does not match")

    allowed = {name for name in ASSETS if name.endswith(".ttf")}
    packaged = {name[len(base):] for name in archive.namelist()
                if name.startswith(base) and name.lower().endswith((".ttf", ".otf", ".ttc", ".otc"))}
    require(allowed == packaged, "Unexpected, missing, commercial or test font in IPA")
    require(set(info["UIAppFonts"]) == allowed, "Mismatch in registered UI fonts")
    for asset, digest in ASSETS.items():
        require(sha256(archive.read(base + asset)).hexdigest() == digest, "Typeface or license changed: " + asset)
    require(not any("FolioQATest" in name or "FolioReviewFixtures" in name for name in archive.namelist()),
            "Simulator fixtures must never be packaged")
    license_path = Path(__file__).resolve().parents[1] / "Folio/Typography/MaterialSymbols-LICENSE.txt"
    require(archive.read(base + license_path.name) == license_path.read_bytes(),
            "Material Symbols Apache 2.0 notice missing or stale")
    require(info.get("UIDesignRequiresCompatibility") is True, "iOS compatibility chrome disabled")
    for asset in ("FolioMarkup.html", "MarkupNotices.txt"):
        source = Path(__file__).resolve().parents[1] / "Folio/Reader/Rich" / asset
        require(archive.read(base + asset) == source.read_bytes(), "Offline Markdown resource missing or stale: " + asset)
    executable = archive.read(base + info["CFBundleExecutable"])
    for marker in (b"folio-review-seawind", b"folio-review-math", b"-folio-review-board",
                   b"FOLIO_QA_FACE", b"-folio-test-session"):
        require(marker not in executable, "The release binary contains a simulator-only route or fixture")
    magic, cpu, _, file_type, commands, _, _, _ = struct.unpack_from("<8I", executable)
    require(magic == 0xFEEDFACF and cpu == 0x0100000C and file_type == 2, "Expected an arm64 Mach-O executable")
    offset = 32
    build_targets = []
    for _ in range(commands):
        command, length = struct.unpack_from("<2I", executable, offset)
        if command == 0x32:
            build_targets.append(struct.unpack_from("<II", executable, offset + 8))
        offset += length
    require(build_targets == [(2, 17 << 16)], "Executable must target iOS 17.0 on an iPhone")
print(f"Verified {ipa}")
