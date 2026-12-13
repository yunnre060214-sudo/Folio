"""Exercise publish.sh with local fixtures. No git remotes, credentials or network."""
from hashlib import sha256
import json
import os
from pathlib import Path
from shutil import copyfile, which
import subprocess
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(which("bash") and which("shasum"), "macOS shell commands unavailable")
class ReleaseChecks(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.bin = self.base / "fake-command"
        self.bin.mkdir()
        for path in ["Scripts/publish.sh", "VERSION", "RELEASE_NOTES.md"]:
            (self.base / path).parent.mkdir(exist_ok=True, parents=True)
            copyfile(ROOT / path, self.base / path)
        self.version = (ROOT / "VERSION").read_text().strip()
        self.ipa = self.base / "dist" / f"Folio-{self.version}.ipa"
        self.ipa.parent.mkdir(exist_ok=True)
        self.ipa.write_bytes(b"not an actual IPA; an offline upload contract test")
        icon = self.base / "Folio/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
        icon.parent.mkdir(parents=True)
        icon.write_bytes(b"test icon bytes")
        self.script("git", '''
case "$1" in
    rev-parse) echo "$GITHUB_SHA" ;;
    ls-remote) if [[ $SCENARIO == conflict ]]; then echo "another"; fi ;;
    *) exit 26 ;;
esac
''')
        self.script("gh", '''
echo "$*" >> cli.log
case "$1 $2" in
    "api "*) if [[ $SCENARIO == stale ]]; then echo "newer"; else echo "$GITHUB_SHA"; fi ;;
    "release view")
        if [[ $SCENARIO == issued ]]; then echo false
        elif [[ $SCENARIO == foreign ]]; then
            if [[ "$*" == *targetCommitish* ]]; then echo "$GITHUB_SHA"; elif [[ "$*" == *author* ]]; then echo foreign; else echo true; fi
        elif [[ $SCENARIO == unrelated ]]; then
            if [[ "$*" == *targetCommitish* ]]; then echo another; else echo true; fi
        else exit 1; fi ;;
    "release create") [[ "$*" == *"--draft"* && "$*" == *"--target $GITHUB_SHA"* ]] ;;
    "release upload") mkdir draft; cp "$4" "$5" "$6" "$7" draft/ ;;
    "release download")
        while [[ $1 != --dir ]]; do shift; done
        cp draft/* "$2/"
        if [[ $SCENARIO == corrupt ]]; then echo garbage >> "$2/Folio-Source.json"; fi ;;
    "release edit") touch published ;;
    *) exit 29 ;;
esac
''')

    def script(self, filename, body):
        path = self.bin / filename
        path.write_text("#!/usr/bin/env bash\nset -eu\n" + body)
        path.chmod(0o700)

    def run_case(self, scenario):
        env = dict(PATH=str(self.bin) + os.pathsep + os.environ["PATH"],
                   GITHUB_REPOSITORY="test/folio", GITHUB_REF="refs/heads/main",
                   GITHUB_SHA="a" * 40, SCENARIO=scenario)
        return subprocess.run(["bash", "Scripts/publish.sh"], cwd=self.base,
                              env=env, stderr=subprocess.PIPE, stdout=subprocess.PIPE)

    def test_draft_readback_then_publish(self):
        result = self.run_case("pass")
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertTrue((self.base / "published").exists())
        feed = json.loads((self.base / "dist/Folio-Source.json").read_text())
        entry = feed["apps"][0]["versions"][0]
        self.assertEqual(entry["sha256"], sha256(self.ipa.read_bytes()).hexdigest())
        self.assertEqual(entry["size"], self.ipa.stat().st_size)
        self.assertTrue(entry["downloadURL"].endswith(f"/v{self.version}/{self.ipa.name}"))

    def test_do_not_overwrite_or_publish_foreign_release(self):
        for scenario in ["stale", "conflict", "unrelated", "foreign", "issued"]:
            with self.subTest(scenario=scenario):
                result = self.run_case(scenario)
                self.assertEqual(result.returncode == 0, scenario == "issued")
                self.assertNotIn("release upload", (self.base / "cli.log").read_text())
                self.assertFalse((self.base / "published").exists())

    def test_readback_mismatch_stops_publication(self):
        self.assertNotEqual(self.run_case("corrupt").returncode, 0)
        self.assertIn("release download", (self.base / "cli.log").read_text())
        self.assertFalse((self.base / "published").exists())
