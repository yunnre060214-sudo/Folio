#!/usr/bin/env bash
# Invoked in a disposable workflow runner. Do not switch a developer's global Xcode.
set -euo pipefail
if ! command -v xcodegen >/dev/null; then brew install xcodegen; fi
export DEVELOPER_DIR="$(python3 - <<'PY'
from pathlib import Path
import re
releases = [(tuple(map(int,m[1].split('.'))), p) for p in Path('/Applications').glob('Xcode_*.app')
            if (m := re.fullmatch(r'Xcode_(\d+(?:\.\d+)*)\.app', p.name))]
print(max(releases)[1] / 'Contents/Developer')
PY
)"
echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
xcodebuild -version
python3 -B - "${1:-iPhone 17}" <<'PY'
import os, sys
sys.path.insert(0, 'Scripts/VisualQA')
from capture import available_phones
phones = [p for p in available_phones() if p["name"] == sys.argv[1]]
if not phones:
    raise SystemExit("No installed simulator for: " + sys.argv[1])
phone = max(phones, key=lambda p:tuple(map(int, p["runtime"].split("iOS-")[-1].split("-"))))
print('Selected', phone['name'], phone['runtime'])
with open(os.environ['GITHUB_ENV'], 'a') as file:
    print('PHONE_ID=' + phone['udid'], file=file)
PY
python3 -B Scripts/design_fonts.py
