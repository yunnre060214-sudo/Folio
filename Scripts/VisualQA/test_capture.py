"""Host-side checks of evidence bookkeeping; no simulated artwork is produced."""

import json
from pathlib import Path
import re
import struct
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import zlib

from capture import HERE, ROOT, NAME_PREFIX, choose_states, compact_reference, export_screenshots, pixel_size, select_devices, run_suite


def png(width, height):
    # Small synthetic inputs only to validate the PNG/index parser.
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data)))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(height * (width + 1))))
            + chunk(b"IEND", b""))


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.raw = self.directory / "attachments"
        self.raw.mkdir()
        self.out = self.directory / "screenshots"

    def attachment(self, name, filename="uuid.png", width=3, height=4, failed=False):
        if Path(filename).name == filename:
            (self.raw / filename).write_bytes(png(width, height))
        return {
            "suggestedHumanReadableName": name,
            "exportedFileName": filename,
            "isAssociatedWithFailure": failed,
        }

    def manifest(self, *attachments):
        (self.raw / "manifest.json").write_text(json.dumps([{
            "testIdentifier": "FolioVisualBaselineTests/testShelfLayoutsAndSearch()",
            "attachments": attachments,
        }]), encoding="utf-8")

    def test_all_swift_names_are_registered_exactly_once(self):
        swift = (ROOT / "UITests" / "FolioVisualBaselineTests.swift").read_text(encoding="utf-8")
        names = re.findall(r'capture\("([a-z0-9-]+)"\)', swift)
        registered = json.loads((HERE / "states.json").read_text(encoding="utf-8"))
        self.assertEqual(len(names), len(set(names)))
        self.assertCountEqual(names, registered.keys())

    def test_capture_failure_cannot_skip_other_appearance_or_turn_green(self):
        phone = {"deviceTypeIdentifier": "test.iPhone", "runtime": "test.iOS", "name": "Test iPhone"}
        with patch("capture.shutil.which", return_value="xcodegen"), \
             patch("capture.run", return_value="test-id"), \
             patch("capture.subprocess.run"), \
             patch("capture.capture_on_device", side_effect=[ValueError("missing A5"), None]) as capture:
            with self.assertRaisesRegex(ValueError, "missing A5"):
                run_suite([phone], ["light", "dark"], self.out, {"A5": {}}, "figma", None)
        self.assertEqual([c.args[1] for c in capture.call_args_list], ["light", "dark"])
        report = json.loads((self.out / "index.json").read_text(encoding="utf-8"))
        self.assertEqual(len(report["failures"]), 1)
        self.assertIn("light: missing A5", report["failures"][0])

    def test_78_design_nodes_match_unique_swift_test_routines(self):
        swift = (ROOT / "UITests" / "FolioVisualBaselineTests.swift").read_text(encoding="utf-8")
        pairs = re.findall(r'func test([A-M][1-6])\(\) throws \{ try captureBoard\("([A-M][1-6])"\)', swift)
        catalog = choose_states("figma")
        self.assertEqual(len(pairs), 78)
        self.assertTrue(all(name == board for name, board in pairs))
        self.assertEqual([name for name, _ in pairs], list(catalog))
        self.assertEqual(len({entry["figma_node_id"] for entry in catalog.values()}), 78)
        self.assertEqual(len({entry["reference_pdf_page"] for entry in catalog.values()}), 78)

    def test_four_shards_are_balanced_and_reconstruct_the_complete_design(self):
        partitions = [choose_states("figma", f"{i}/4") for i in range(1, 5)]
        self.assertEqual([len(p) for p in partitions], [20, 20, 19, 19])
        self.assertEqual([board for partition in partitions for board in partition], list(choose_states("figma")))
        self.assertEqual(list(choose_states("figma", boards=["H6", "A1"])), ["H6", "A1"])
        for malformed in ["0/4", "4/3", "1/100", "2", "3/0"]:
            with self.assertRaises(ValueError):
                choose_states("figma", malformed)
        with self.assertRaises(ValueError):
            choose_states("figma", boards=["A1", "A1"])
        with self.assertRaises(ValueError):
            choose_states("figma", boards=["N1"])

    def test_figma_capture_retains_board_provenance_and_export_supports_failure_partials(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}A1_0.png"))
        plan = choose_states("figma", boards=["A1", "B1"])
        result, = export_screenshots(self.raw, self.out, plan, allow_incomplete=True)
        self.assertEqual(result["state"], "A1")
        self.assertEqual(result["figma_node_id"], "2:138")
        self.assertEqual(result["reference_pdf_page"], 3)
        self.assertNotIn("B1.png", {p.name for p in self.out.iterdir()})

    def test_index_uses_unchanged_png_name_and_dimensions(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}first_0.png"),
                      self.attachment("Automatic Screenshot.png", "auto.png"),
                      self.attachment(f"{NAME_PREFIX}ignored.png", "failed.png", failed=True))
        result, = export_screenshots(self.raw, self.out, {"first": "第一张"})
        self.assertEqual(result["file"], "screenshots/first.png")
        self.assertEqual(result["figma_comparison"], "not_performed")
        self.assertEqual(result["description"], "第一张")
        self.assertEqual((result["width"], result["height"]), (3, 4))
        self.assertRegex(result["sha256"], "^[a-f0-9]{64}$")
        self.assertEqual((self.out / "first.png").read_bytes(), (self.raw / "uuid.png").read_bytes())
        self.assertEqual(sorted(p.name for p in self.out.iterdir()), ["first.png"])

    def test_missing_named_capture_fails_before_copy(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}first.png"))
        with self.assertRaisesRegex(ValueError, "Missing screenshot states: second"):
            export_screenshots(self.raw, self.out, {"first": "", "second": ""})
        self.assertFalse(self.out.exists())

    def test_duplicate_named_capture_fails_before_copy(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}first_0.png"),
                      self.attachment(f"{NAME_PREFIX}first_1.png", "second.png"))
        with self.assertRaisesRegex(ValueError, "duplicate"):
            export_screenshots(self.raw, self.out, {"first": ""})
        self.assertFalse(self.out.exists())

    def test_unregistered_named_capture_fails_before_copy(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}first.png"))
        with self.assertRaisesRegex(ValueError, "Unexpected"):
            export_screenshots(self.raw, self.out, {"second": ""})
        self.assertFalse(self.out.exists())

    def test_mismatched_dimensions_fail_before_copy(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}first.png"),
                      self.attachment(f"{NAME_PREFIX}second.png", "second.png", width=2))
        with self.assertRaisesRegex(ValueError, "Mixed dimensions"):
            export_screenshots(self.raw, self.out, {"first": "", "second": ""})
        self.assertFalse(self.out.exists())

    def test_outside_attachment_path_is_rejected(self):
        self.manifest(self.attachment(f"{NAME_PREFIX}first.png", "../outside.png"))
        with self.assertRaisesRegex(ValueError, "Invalid exported attachment"):
            export_screenshots(self.raw, self.out, {"first": ""})

    def test_partial_png_is_rejected(self):
        self.assertEqual(pixel_size(png(3, 4)), (3, 4))
        with self.assertRaisesRegex(ValueError, "complete PNG"):
            pixel_size(png(3, 4)[:-1])

    def test_compact_hardware_uses_only_supported_types_on_the_selected_runtime(self):
        reference = {"name": "iPhone 17e", "runtime": "ios26", "udid": "only-a-reference"}
        se_model = {"name": "iPhone SE (3rd generation)",
                    "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation"}
        mini = {"name": "iPhone 13 mini",
                "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-13-mini"}
        runtime = {"identifier": "ios26", "supportedDeviceTypes": [mini, se_model]}
        self.assertEqual(compact_reference(reference, [runtime]),
                         {"name": se_model["name"], "runtime": "ios26", "deviceTypeIdentifier": se_model["identifier"]})
        self.assertEqual(compact_reference(reference, [{"identifier": "ios26", "supportedDeviceTypes": [mini]}])["name"],
                         mini["name"])
        self.assertEqual(compact_reference(reference, [{"identifier": "ios26"}]), reference)
        with self.assertRaisesRegex(ValueError, "no longer"):
            compact_reference(reference, [{"identifier": "ios18"}])
        with self.assertRaisesRegex(ValueError, "No supported compact"):
            compact_reference({"name": "iPhone 17", "runtime": "ios26"}, [{"identifier": "ios26"}])

    def test_duplicate_or_ambiguous_device_selectors_are_rejected(self):
        devices = [{"name": "iPhone 17", "udid": "one"}, {"name": "iPhone 17", "udid": "two"}]
        self.assertEqual(select_devices(devices, ["one"]), devices[:1])
        with self.assertRaisesRegex(ValueError, "Expected one"):
            select_devices(devices, ["iPhone 17"])
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            select_devices(devices, ["one", "one"])


if __name__ == "__main__":
    unittest.main()
