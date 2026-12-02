#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(tr -d '[:space:]' < VERSION)
tag="v$version"
ipa="dist/Folio-$version.ipa"
icon="Folio/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
source="dist/Folio-Source.json"
base="https://github.com/$GITHUB_REPOSITORY"
[[ "$GITHUB_REF" == refs/heads/main && -s "$ipa" ]]

if gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
    if [[ "$(gh release view "$tag" --repo "$GITHUB_REPOSITORY" --json isDraft --jq .isDraft)" != true ]]; then
        echo "$tag already published. Change VERSION to publish a new build."
        exit 0
    fi
else
    gh release create "$tag" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --draft \
        --title "Folio $version" --notes-file RELEASE_NOTES.md
fi

python3 - "$base" "$tag" "$ipa" "$source" <<'PY'
import datetime
import hashlib
import json
from pathlib import Path
import sys

base, tag, ipa, destination = sys.argv[1:]
ipa = Path(ipa)
version = tag.removeprefix("v")
notes = Path("RELEASE_NOTES.md").read_text().strip()
date = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
icon = f"{base}/releases/latest/download/Folio-Icon.png"
feed = {
    "name": "Folio",
    "identifier": "io.github.yunnre060214.folio.source",
    "sourceURL": f"{base}/releases/latest/download/Folio-Source.json",
    "iconURL": icon,
    "website": base,
    "apps": [{
        "name": "Folio",
        "bundleIdentifier": "io.github.yunnre060214.folio",
        "developerName": "Folio",
        "localizedDescription": "iPhone 本地小说阅读器。支持 TXT、EPUB 和 Markdown。",
        "iconURL": icon,
        "tintColor": "000000",
        "version": version,
        "versionDate": date,
        "versionDescription": notes,
        "downloadURL": f"{base}/releases/download/{tag}/{ipa.name}",
        "size": ipa.stat().st_size,
        "versions": [{
            "version": version,
            "date": date,
            "localizedDescription": notes,
            "downloadURL": f"{base}/releases/download/{tag}/{ipa.name}",
            "size": ipa.stat().st_size,
            "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(),
            "minOSVersion": "17.0"
        }]
    }]
}
Path(destination).write_text(json.dumps(feed, ensure_ascii=False, indent=2) + "\n")
PY

cp "$icon" dist/Folio-Icon.png
gh release upload "$tag" "$ipa" "$source" dist/Folio-Icon.png --clobber --repo "$GITHUB_REPOSITORY"
gh release edit "$tag" --draft=false --latest --repo "$GITHUB_REPOSITORY"
