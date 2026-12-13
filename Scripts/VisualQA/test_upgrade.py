"""Host-only contract tests: no Apple tooling, simulator, or GitHub connection."""
from pathlib import Path
import json
import os
import plistlib
import struct
import subprocess
import unittest
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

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

    def test_process_verification_retries_timeouts_and_requires_a_fresh_pid_match(self):
        command = ["simctl", "spawn", "device", "launchctl", "list"]
        listing = f"PID Status Label\n123 0 UIKitApplication:{upgrade.BUNDLE}[0x9e8d][rb-legacy]\n"
        trail = [subprocess.TimeoutExpired(command, attempt) for attempt in (30, 60)] + [listing]
        with patch.object(upgrade, "simctl", side_effect=trail) as sim:
            upgrade.assert_running(self.root, "device", 123)
        self.assertEqual([call.kwargs["timeout"] for call in sim.call_args_list], [30, 60, 90])
        self.assertTrue(all(call.args == (self.root, "spawn", "device", "launchctl", "list") and
                            call.kwargs["capture"] for call in sim.call_args_list))

    def test_process_verification_never_retries_a_wrong_live_pid_or_bundle(self):
        # The expected app runs under a different PID: the asked-about PID belongs to
        # an unrelated prefix look-alike, and another listing entry is not running.
        listing = (f"PID Status Label\n123 0 UIKitApplication:{upgrade.BUNDLE}.other[0x4]\n"
                   f"456 0 UIKitApplication:{upgrade.BUNDLE}[0x5]\n"
                   f"- 0 UIKitApplication:{upgrade.BUNDLE}[0x6]\n")
        for lead in ([], [subprocess.TimeoutExpired(["simctl"], 30)]):
            with self.subTest(prior_timeouts=len(lead)):
                with patch.object(upgrade, "simctl", side_effect=lead + [listing]) as sim:
                    with self.assertRaisesRegex(ValueError, "expected Folio application process is not running"):
                        upgrade.assert_running(self.root, "device", 123)
                self.assertEqual(sim.call_count, len(lead) + 1)

    def test_process_verification_fails_after_at_most_three_timeouts(self):
        command = ["simctl", "spawn", "device", "launchctl", "list"]
        errors = [subprocess.TimeoutExpired(command, timeout) for timeout in (30, 60, 90)]
        with patch.object(upgrade, "simctl", side_effect=errors) as sim:
            with self.assertRaises(subprocess.TimeoutExpired) as caught:
                upgrade.assert_running(self.root, "device", 123)
        self.assertIs(caught.exception, errors[-1])
        bounds = [call.kwargs["timeout"] for call in sim.call_args_list]
        self.assertEqual(bounds, [30, 60, 90])
        self.assertLessEqual(sum(bounds), 180)

    def test_process_verification_does_not_retry_other_simctl_failures(self):
        failure = subprocess.CalledProcessError(1, ["simctl", "spawn"])
        with patch.object(upgrade, "simctl", side_effect=failure) as sim:
            with self.assertRaises(subprocess.CalledProcessError) as caught:
                upgrade.assert_running(self.root, "device", 123)
        self.assertIs(caught.exception, failure)
        sim.assert_called_once()

    def test_process_verification_respects_the_existing_screenshot_deadline(self):
        timeout = subprocess.TimeoutExpired(["simctl"], 10)
        with patch.object(upgrade.time, "monotonic", side_effect=[100, 110]), \
             patch.object(upgrade, "simctl", side_effect=timeout) as sim:
            with self.assertRaises(subprocess.TimeoutExpired) as caught:
                upgrade.assert_running(self.root, "device", 123, deadline=110)
        self.assertIs(caught.exception, timeout)
        sim.assert_called_once_with(self.root, "spawn", "device", "launchctl", "list", capture=True, timeout=10)

    def test_capture_rejects_truncated_or_landscape_png(self):
        def signature(width, height):
            # The contract helper checks the real simctl PNG envelope only.
            return upgrade.PNG + struct.pack(">II", width, height) + b"\0" * 14 + upgrade.IEND

        self.assertEqual(upgrade.png_size(signature(1206, 2622)), (1206, 2622))
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            upgrade.png_size(signature(1206, 2622)[:-4])
        with self.assertRaisesRegex(ValueError, "portrait"):
            upgrade.png_size(signature(2622, 1206))


    def png_envelope(self, padding):
        # Mocked simulator output for process handling only, never CI screenshot evidence.
        return upgrade.PNG + struct.pack(">II", 1206, 2622) + padding * 14 + upgrade.IEND

    def fake_capture(self, frames):
        inputs = iter(frames)

        def run_capture(devices, opcode, udid, action, kind, output, **kwargs):
            self.assertEqual((opcode, action, kind), ("io", "screenshot", "--type=png"))
            Path(output).write_bytes(next(inputs))

        return run_capture

    def test_ocr_timeout_retries_and_saves_only_successful_raw_capture(self):
        first, second = self.png_envelope(b"A"), self.png_envelope(b"B")
        destination = self.root / "normal.png"
        logger = Mock()
        timeout = subprocess.TimeoutExpired(["VerifyShelf"], 55)
        hit = subprocess.CompletedProcess(["VerifyShelf"], 0)
        with patch.object(upgrade, "simctl", side_effect=self.fake_capture([first, second])), \
             patch.object(upgrade, "assert_running") as running, \
             patch.object(upgrade.subprocess, "run", side_effect=[timeout, hit]) as ocr, \
             patch.object(upgrade.time, "sleep"):
            result = upgrade.screenshot(self.root, "device", 123, destination, self.root / "VerifyShelf", log=logger)
        self.assertEqual(result["ocr_mode"], "full-frame")
        self.assertEqual(result["ocr_attempts"], 2)
        self.assertEqual(result["ocr_timeouts"], 1)
        self.assertTrue(result["synthetic_title_present"])
        self.assertEqual(destination.read_bytes(), second)
        self.assertEqual(result["sha256"], upgrade.sha256(second).hexdigest())
        self.assertFalse(destination.with_suffix(".pending.png").exists())
        self.assertEqual([call.args[0][-1] for call in ocr.call_args_list], ["shelf-region", "full-frame"])
        self.assertEqual([call.kwargs["timeout"] for call in ocr.call_args_list], [55, 65])
        self.assertEqual(running.call_count, 3)
        logger.assert_called_once()
        self.assertIn("Vision timed out", logger.call_args.args[0])

    def test_ocr_foreground_success_after_regional_miss_requires_full_title(self):
        data = self.png_envelope(b"C")
        destination = self.root / "normal.png"
        miss = subprocess.CompletedProcess(["VerifyShelf"], 3)
        hit = subprocess.CompletedProcess(["VerifyShelf"], 0)
        with patch.object(upgrade, "simctl", side_effect=self.fake_capture([data, data])), \
             patch.object(upgrade, "assert_running"), patch.object(upgrade.time, "sleep"), \
             patch.object(upgrade.subprocess, "run", side_effect=[miss, hit]):
            result = upgrade.screenshot(self.root, "device", 123, destination, self.root / "VerifyShelf")
        self.assertEqual(result["ocr_mode"], "full-frame")
        self.assertEqual(result["ocr_timeouts"], 0)
        self.assertEqual(destination.read_bytes(), data)

    def test_ocr_exhaustion_and_invalid_result_never_produce_evidence(self):
        scenarios = (
            (subprocess.TimeoutExpired(["VerifyShelf"], 55), len(upgrade.OCR_ATTEMPTS), r"4 Vision attempts, 4 timeouts"),
            (subprocess.CompletedProcess(["VerifyShelf"], 3), len(upgrade.OCR_ATTEMPTS), r"4 Vision attempts, 0 timeouts"),
            (subprocess.CompletedProcess(["VerifyShelf"], 4), 1, "Vision failed"),
        )
        for answer, attempts, error in scenarios:
            with self.subTest(answer=answer):
                destination = self.root / "never-verified.png"
                images = [self.png_envelope(b"D")] * attempts
                with patch.object(upgrade, "simctl", side_effect=self.fake_capture(images)), \
                     patch.object(upgrade, "assert_running"), patch.object(upgrade.time, "sleep"), \
                     patch.object(upgrade.subprocess, "run", side_effect=[answer] * attempts) as ocr:
                    with self.assertRaisesRegex(ValueError, error):
                        upgrade.screenshot(self.root, "device", 123, destination, self.root / "VerifyShelf", log=Mock())
                self.assertEqual(ocr.call_count, attempts)
                self.assertFalse(destination.exists())
                self.assertFalse(destination.with_suffix(".pending.png").exists())

    def test_ocr_total_budget_limits_subprocess_timeout_and_retries(self):
        destination = self.root / "over-budget.png"
        with patch.object(upgrade, "OCR_BUDGET", 20), \
             patch.object(upgrade, "simctl", side_effect=self.fake_capture([self.png_envelope(b"E")])), \
             patch.object(upgrade, "assert_running"), \
             patch.object(upgrade.time, "monotonic", side_effect=[0, 0, 0, 5, 20, 20]), \
             patch.object(upgrade.subprocess, "run", side_effect=subprocess.TimeoutExpired(["VerifyShelf"], 15)) as ocr:
            with self.assertRaisesRegex(ValueError, "1 Vision attempts, 1 timeouts"):
                upgrade.screenshot(self.root, "device", 123, destination, self.root / "VerifyShelf", log=Mock())
        ocr.assert_called_once()
        self.assertEqual(ocr.call_args.kwargs["timeout"], 15)
        self.assertFalse(destination.exists())

    def test_ocr_cannot_substitute_a_modified_screenshot_or_a_dead_app(self):
        destination = self.root / "normal.png"
        hit = subprocess.CompletedProcess(["VerifyShelf"], 0)

        def altered(arguments, **kwargs):
            Path(arguments[1]).write_bytes(self.png_envelope(b"X"))
            return hit

        with patch.object(upgrade, "simctl", side_effect=self.fake_capture([self.png_envelope(b"F")])), \
             patch.object(upgrade, "assert_running"), patch.object(upgrade.subprocess, "run", side_effect=altered):
            with self.assertRaisesRegex(ValueError, "original simulator PNG changed"):
                upgrade.screenshot(self.root, "device", 123, destination, self.root / "VerifyShelf")
        self.assertFalse(destination.exists())

        with patch.object(upgrade, "simctl", side_effect=self.fake_capture([self.png_envelope(b"F")])), \
             patch.object(upgrade, "assert_running", side_effect=[None, ValueError("App died")]), \
             patch.object(upgrade.subprocess, "run", return_value=hit):
            with self.assertRaisesRegex(ValueError, "App died"):
                upgrade.screenshot(self.root, "device", 123, destination, self.root / "VerifyShelf")
        self.assertFalse(destination.exists())
        self.assertFalse(destination.with_suffix(".pending.png").exists())


if __name__ == "__main__":
    unittest.main()
