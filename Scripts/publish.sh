#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(tr -d '[:space:]' < VERSION)
tag="v$version"
ipa="dist/Folio-$version.ipa"
icon="Folio/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
source="dist/Folio-Source.json"
base="https://github.com/$GITHUB_REPOSITORY"
[[ "$GITHUB_REF" == refs/heads/main && -s "$ipa" && "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Refusing invalid release input."; exit 1; }
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || { echo "Checked-out commit mismatch."; exit 1; }

ensure_target() {
    local tagged current
    current=$(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha)
    tagged=$(git ls-remote --tags origin "refs/tags/$tag" | cut -f1)
    [[ "$current" == "$GITHUB_SHA" ]] || { echo "Refusing to publish a stale build of main."; return 1; }
    [[ -z "$tagged" || "$tagged" == "$GITHUB_SHA" ]] || { echo "Tag already targets another commit."; return 1; }
}
ensure_target

if gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
    if [[ "$(gh release view "$tag" --repo "$GITHUB_REPOSITORY" --json isDraft --jq .isDraft)" != true ]]; then
        echo "$tag already published. Change VERSION to publish a new build."
        exit 0
    fi
    # Only resume a draft created by this job for this exact revision.
    target=$(gh release view "$tag" --repo "$GITHUB_REPOSITORY" --json targetCommitish --jq .targetCommitish)
    author=$(gh release view "$tag" --repo "$GITHUB_REPOSITORY" --json author --jq .author.login)
    if [[ "$target" != "$GITHUB_SHA" || "$author" != "github-actions[bot]" ]]; then
        echo "Refusing to modify a draft owned by someone else or targeting another revision."
        exit 1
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
        "tintColor": "08665B",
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
(
    cd dist
    shasum -a 256 "Folio-$version.ipa" Folio-Source.json Folio-Icon.png > SHA256SUMS.txt
)
gh release upload "$tag" "$ipa" "$source" dist/Folio-Icon.png dist/SHA256SUMS.txt --clobber --repo "$GITHUB_REPOSITORY"
# Verify the actual files served by GitHub while they are still private to the draft.
review=$(mktemp -d)
trap 'rm -rf "$review"' EXIT
gh release download "$tag" --repo "$GITHUB_REPOSITORY" --dir "$review" \
    -p "Folio-$version.ipa" -p Folio-Source.json -p Folio-Icon.png -p SHA256SUMS.txt
cmp dist/SHA256SUMS.txt "$review/SHA256SUMS.txt"
(cd "$review" && shasum -a 256 -c SHA256SUMS.txt)
ensure_target
gh release edit "$tag" --draft=false --latest --repo "$GITHUB_REPOSITORY"
