"""Host-only contract tests: no Apple tooling, simulator, or GitHub connection."""
from pathlib import Path
import json
import os
import plistlib
import struct
import unittest
from tempfile import TemporaryDirectory
from unittest.mock import patch

import upgrade


def json_bytes(value):
    return json.dumps(value, ensure_ascii=False).encode("utf-8")


class ContractTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.font = b"fixture font bytes only"
        self.identifier = "A0300000-0000-4000-8000-000000000001"
        self.document = f"Books/{self.identifier}.json"
        self.font_path = "Fonts/A0300000-0000-4000-8000-000000000002.ttf"

    def old_fixture(self):
        # This never runs a simulator or serves as upgrade evidence. Actual CI gets its
        # input bytes exclusively from the pinned v2.9 binary.
        text = "窗外的雨停了。她合上书，又翻开了下一页。\n" * 100
        doc = {"text": text, "chapters": [{"start": 0, "bodyStart": 0, "number": "",
                                           "title": "试读章节", "opensPage": False}]}
        book = [{"id": self.identifier, "title": upgrade.SEED_TITLE, "format": "txt", "position": 0,
                 "length": len(text.encode("utf-16-le")) // 2,
                 "marks": [dict(zip(("id", "kind", "offset", "quote", "note"), fields))
                           for fields in upgrade.SEED_MARKS]}]
        inventory = json_bytes(book)
        return {"library.json": inventory, "library-recovery.json": inventory,
                "appearance.json": json_bytes({"interface": "system", "reading": "appearance"}),
                self.document: json_bytes(doc), self.font_path: self.font}

    def test_local_and_self_hosted_environments_are_refused(self):
        for platform, info in [("linux", {}), ("darwin", {}),
                               ("darwin", {"GITHUB_ACTIONS": "true", "RUNNER_OS": "macOS",
                                           "RUNNER_ENVIRONMENT": "self-hosted"})]:
            with self.assertRaisesRegex(ValueError, "GitHub-hosted"):
                upgrade.hosted_environment(info, platform, self.root)

    def test_runtime_selects_latest_available_iphone_17_runtime_by_numeric_version(self):
        prefix = "com.apple.CoreSimulator.SimRuntime."

        def make(version, available=True, phone=True, os="iOS"):
            return {"version": version, "isAvailable": available,
                    "identifier": prefix + os + "-" + version.replace(".", "-"),
                    "supportedDeviceTypes": [{"identifier": upgrade.DEVICE_TYPE if phone else "iPhone 16"}]}

        self.assertEqual(upgrade.choose_runtime([
            make("26.5"), make("26.6"), make("26.10"), make("26.11", available=False), make("26.12", phone=False),
            make("27.0", os="watchOS"),
        ]), prefix + "iOS-26-10")
        with self.assertRaisesRegex(ValueError, "No usable"):
            upgrade.choose_runtime([make("26.5", available=False)])

    def test_seed_copy_preserves_all_bytes_and_rejects_overwrite(self):
        source = self.root / "Folio-UI-TEST"
        standard = self.root / "Library" / "Application Support" / "Folio"
        fixture = self.old_fixture()
        upgrade.copy_into_empty_library(source, fixture, self.root)
        (source / "qa-font.ttf").write_bytes(self.font)
        paths = upgrade.fixture_paths(source, self.font)
        self.assertEqual(paths, set(fixture))
        observed = upgrade.read_inventory(source, paths, allow_test_input=True)
        upgrade.copy_into_empty_library(standard, observed, self.root)
        upgrade.compare_inventory(fixture, upgrade.read_inventory(standard, paths), "copied")
        self.assertFalse((standard / "qa-font.ttf").exists())
        self.assertEqual(len(upgrade.manifest(observed)), 5)
        with self.assertRaisesRegex(ValueError, "existing"):
            upgrade.copy_into_empty_library(standard, observed, self.root)
        self.assertEqual(upgrade.read_inventory(standard, paths), fixture)

    def make_seeded_container(self):
        device = self.root / "A0300000-0000-4000-8000-000000000003"
        data = device / "data" / "Containers" / "Data" / "Application" / "A0300000-0000-4000-8000-000000000004"
        data.mkdir(parents=True)
        fixture = self.old_fixture()
        upgrade.copy_into_empty_library(data / "Library" / "Application Support" / "Folio", fixture, data)
        token = upgrade.create_continuity_marker(data, device)
        return device, data, fixture, token

    def test_continuity_accepts_new_uuid_without_replaying_marker_or_data(self):
        device, data, fixture, token = self.make_seeded_container()
        self.assertEqual(len(token), 32)
        initial = upgrade.verify_continuity(data, device, fixture, token, "initial path")
        self.assertTrue(initial["marker_verified"])
        self.assertEqual(initial["validated_file_count"], 5)
        marker = upgrade.application_support(data, device) / upgrade.CONTINUITY_MARKER
        self.assertEqual(marker.read_bytes(), token)
        self.assertNotIn(upgrade.CONTINUITY_MARKER, fixture)
        # Marker creation is a single exclusive write before installation.
        with self.assertRaises(FileExistsError):
            upgrade.create_continuity_marker(data, device)
        moved = data.rename(data.with_name("A0300000-0000-4000-8000-000000000005"))
        self.assertNotEqual(data, moved)
        self.assertFalse(data.exists())
        for stage in ("after install, before launch", "after candidate cold launch 1", "after candidate cold launch 2"):
            checkpoint = upgrade.verify_continuity(moved, device, fixture, token, stage)
            self.assertEqual(checkpoint, {"stage": stage, "marker_verified": True, "validated_file_count": 5})
        self.assertEqual((upgrade.application_support(moved, device) / upgrade.CONTINUITY_MARKER).read_bytes(), token)

    def test_missing_or_tampered_continuity_marker_fails_with_intact_data(self):
        device, data, fixture, token = self.make_seeded_container()
        marker = upgrade.application_support(data, device) / upgrade.CONTINUITY_MARKER
        marker.unlink()
        with self.assertRaisesRegex(ValueError, "missing or invalid continuity marker"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")
        marker.write_bytes(bytes([token[0] ^ 0xFF]) + token[1:])
        with self.assertRaisesRegex(ValueError, "continuity marker changed"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")
        marker.write_bytes(token + b"extra")
        with self.assertRaisesRegex(ValueError, "continuity marker changed"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")

    def test_continuity_rejects_data_loss_despite_correct_marker(self):
        device, data, fixture, token = self.make_seeded_container()
        library = upgrade.application_support(data, device) / "Folio"
        (library / self.document).unlink()
        with self.assertRaisesRegex(ValueError, "Missing one or more"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")
        (library / self.document).write_bytes(b"altered body")
        with self.assertRaisesRegex(ValueError, "changed seeded file"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")

    def test_continuity_rejects_same_bytes_outside_the_selected_private_device(self):
        device, data, fixture, token = self.make_seeded_container()
        other = self.root / "unrelated-device"
        moved = data.rename(other)
        with self.assertRaisesRegex(ValueError, "escaped"):
            upgrade.verify_continuity(moved, device, fixture, token, "after install")
        data.symlink_to(moved, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "escaped"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")

    def test_continuity_refuses_symlinked_marker_support_or_library(self):
        device, data, fixture, token = self.make_seeded_container()
        support = upgrade.application_support(data, device)
        marker = support / upgrade.CONTINUITY_MARKER
        outside = self.root / "matching-external-marker"
        outside.write_bytes(token)
        marker.unlink()
        marker.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "missing or invalid continuity marker"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")
        marker.unlink()
        marker.write_bytes(token)

        library = support / "Folio"
        external_library = library.rename(self.root / "external-library")
        library.symlink_to(external_library, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "Missing app library"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")
        library.unlink()
        external_library.rename(library)
        outside_support = support.rename(self.root / "external-support")
        support.symlink_to(outside_support, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "Invalid simulator Application Support"):
            upgrade.verify_continuity(data, device, fixture, token, "after install")

    def test_wrong_font_or_edited_file_is_rejected(self):
        fixture = self.old_fixture()
        standard = self.root / "Folio"
        upgrade.copy_into_empty_library(standard, fixture, self.root)
        with self.assertRaisesRegex(ValueError, "font bytes"):
            upgrade.fixture_paths(standard, b"wrong")
        (standard / self.document).write_bytes(b"new")
        with self.assertRaisesRegex(ValueError, "changed seeded file"):
            upgrade.compare_inventory(fixture, upgrade.read_inventory(standard, set(fixture)), "mutated")
        (standard / "reading.json").write_bytes(b"{}")
        with self.assertRaisesRegex(ValueError, "Unexpected file"):
            upgrade.read_inventory(standard, set(fixture))

    def test_symlinked_destination_and_inventory_are_rejected(self):
        container = self.root / "container"
        container.mkdir()
        backdoor = container / "elsewhere"
        backdoor.symlink_to(self.root, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "escaped"):
            upgrade.copy_into_empty_library(backdoor / "Folio", self.old_fixture(), container)
        self.assertFalse((self.root / "Folio").exists())
        folder = container / "unofficial"
        folder.mkdir()
        (folder / "library.json").symlink_to(self.root / "not-a-file")
        with self.assertRaisesRegex(ValueError, "symbolic link"):
            upgrade.read_inventory(folder, {"library.json"})

    def test_simulator_app_platform_bundle_and_version_are_checked(self):
        app = self.root / "Folio.app"
        app.mkdir()
        binary = app / "Folio"
        binary.write_bytes(b"legacy")
        info = {"CFBundleIdentifier": upgrade.BUNDLE, "CFBundleShortVersionString": "2.9.0",
                "CFBundleSupportedPlatforms": ["iPhoneSimulator"], "CFBundleVersion": "5",
                "CFBundleExecutable": "Folio"}
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        self.assertEqual(upgrade.app_descriptor(app, "2.9.0")["version"], "2.9.0")
        with self.assertRaisesRegex(ValueError, "different version"):
            upgrade.app_descriptor(app, "3.0.0")
        info["CFBundleSupportedPlatforms"] = ["iPhoneOS"]
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        with self.assertRaisesRegex(ValueError, "not an iOS Simulator"):
            upgrade.app_descriptor(app, "2.9.0")

    def test_normal_launch_does_not_inherit_seed_environment(self):
        with patch.dict(os.environ, {"SIMCTL_CHILD_FOLIO_QA_FACE": "stale", "SIMCTL_CHILD_OTHER": "value"}):
            with patch.object(upgrade, "simctl", return_value=upgrade.BUNDLE + ": 123") as sim:
                self.assertEqual(upgrade.launch(self.root, "device"), 123)
                self.assertEqual(sim.call_args.args, (self.root, "launch", "device", upgrade.BUNDLE))
                self.assertFalse(any(key.startswith("SIMCTL_CHILD_") for key in sim.call_args.kwargs["env"]))
                upgrade.launch(self.root, "device", ("-debug-test",), b"qa")
                self.assertEqual(sim.call_args.args[-1], "-debug-test")
                self.assertEqual(sim.call_args.kwargs["env"]["SIMCTL_CHILD_FOLIO_QA_FACE"], "cWE=")

    def test_capture_rejects_truncated_or_landscape_png(self):
        def signature(width, height):
            # The contract helper checks the real simctl PNG envelope only.
            return upgrade.PNG + struct.pack(">II", width, height) + b"\0" * 14 + upgrade.IEND

        self.assertEqual(upgrade.png_size(signature(1206, 2622)), (1206, 2622))
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            upgrade.png_size(signature(1206, 2622)[:-4])
        with self.assertRaisesRegex(ValueError, "portrait"):
            upgrade.png_size(signature(2622, 1206))


if __name__ == "__main__":
    unittest.main()
