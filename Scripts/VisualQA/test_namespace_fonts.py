"""Offline integrity and namespace tests for the bundled typeface transformer."""
from pathlib import Path
import hashlib
import struct
import sys
import unittest


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts"))
from namespace_fonts import namespace_font


def font_tables(blob):
    count, = struct.unpack_from(">H", blob, 4)
    return {tag: (checksum, offset, blob[offset:offset + length])
            for tag, checksum, offset, length in
            struct.iter_unpack(">4sIII", blob[12:12 + 16 * count])}


def names_of(table):
    fmt, count, storage = struct.unpack_from(">3H", table)
    assert fmt == 0
    records = {}
    for rec in struct.iter_unpack(">6H", table[6:6 + 12 * count]):
        plat, enc, lang, nid, size, off = rec
        records[(plat, enc, lang, nid)] = table[storage + off:storage + off + size]
    return records


def toy_font():
    names = {
        0: "Reserved Font Name Source",
        1: "Test Typeface",
        2: "Regular",
        3: "1.0;TEST;Test-Regular",
        4: "Test Typeface Regular",
        6: "Test-Regular",
        7: "Test family copyright holder trade mark",
        13: "SIL OFL 1.1",
        16: "Test Typeface",
        17: "Regular",
        21: "Test Typeface",
        22: "Regular",
        25: "Test",
        256: "Weight",
        257: "Medium",
        258: "Test-Medium",
    }
    name_dir = bytearray()
    name_strings = bytearray()
    for name_id, string in names.items():
        for platform, encoding, lang, codec in [(1, 0, 0, "mac_roman"), (3, 1, 0x0409, "utf-16-be")]:
            value = string.encode(codec)
            name_dir.extend(struct.pack(">6H", platform, encoding, lang, name_id, len(value), len(name_strings)))
            name_strings.extend(value)
    name = struct.pack(">3H", 0, len(name_dir) // 12, len(name_dir) + 6) + name_dir + name_strings
    var_axis = struct.pack(">4siiiHH", b"wght", 100 << 16, 400 << 16, 900 << 16, 0, 256)
    var_instance = struct.pack(">HHiH", 257, 0, 500 << 16, 258)
    fvar = struct.pack(">8H", 1, 0, 16, 2, 1, 20, 1, 10) + var_axis + var_instance
    tables = {b"name": name, b"fvar": fvar, b"head": bytes(range(54)), b"glyf": bytes(range(130)),
              b"DSIG": b"signature", b"GPOS": bytes(range(90))}
    header = b"\0\1\0\0" + struct.pack(">4H", len(tables), 64, 2, 32)
    directory = bytearray()
    payload = bytearray()
    for tag, data in tables.items():
        directory.extend(struct.pack(">4sIII", tag, 0, 12 + len(tables) * 16 + len(payload), len(data)))
        payload.extend(data + b"\0" * (-len(data) % 4))
    return header + directory + payload


class TypefaceNamespaceTests(unittest.TestCase):
    def test_styles_license_and_payload_are_unchanged(self):
        original = font_tables(toy_font())
        patched = font_tables(namespace_font(toy_font()))
        self.assertEqual(patched.keys(), original.keys() - {b"DSIG"})
        for tag in patched.keys() - {b"head", b"name"}:
            self.assertEqual(patched[tag][2], original[tag][2], tag)
        a, b = original[b"head"][2], patched[b"head"][2]
        self.assertEqual(a[:8] + a[12:], b[:8] + b[12:])
        before, after = [names_of(t[b"name"][2]) for t in (original, patched)]
        self.assertEqual(before.keys(), after.keys())
        for key in before:
            nid, codec = key[3], "mac_roman" if key[0] == 1 else "utf-16-be"
            prefix = "FolioUI " if nid in {1, 3, 4, 16, 21} else "FolioUI" if nid in {6, 25, 258} else ""
            self.assertEqual(after[key], prefix.encode(codec) + before[key], key)

    def test_checksum_directory_and_whole_sfnt(self):
        out = namespace_font(toy_font())

        def checksum(blob):
            padded = blob + b"\0" * (-len(blob) % 4)
            return sum(word[0] for word in struct.iter_unpack(">I", padded)) & 0xFFFFFFFF

        self.assertEqual(checksum(out), 0xB1B0AFBA)
        for tag, (recorded, offset, table) in font_tables(out).items():
            self.assertEqual(offset % 4, 0)
            if tag == b"head":
                table = table[:8] + b"\0" * 4 + table[12:]
            self.assertEqual(checksum(table), recorded, tag)

    def test_idempotence_and_corruption_are_not_silently_accepted(self):
        original = toy_font()
        x = namespace_font(original)
        self.assertEqual(x, namespace_font(original))
        for bad in [x, original[:-50], b"ttcf" + original[4:], b""]:
            with self.assertRaises(ValueError):
                namespace_font(bad)

    def test_all_available_pinned_originals(self):
        # A clean, offline checkout may omit the two large pinned source files.
        expect = {
            "DMSans.ttf": ("d6f4ce5325cc4e89f6144197bf27e11871b52973b601f679445b2e212743f09d", "DMSans-9ptRegular"),
            "Newsreader.ttf": ("9c92d2092f1d61ec9c5eaf13740dc5db1aced044a6325a6b0f2d0e4a2ef42783", "Newsreader16pt-Regular"),
            "NotoSansSC.ttf": ("51bc0cc135f3720489708ff41aac394dd810f1079e6e97f7f61d9fd59c6c0852", "NotoSansSC-Thin"),
            "NotoSerifSC.ttf": ("a523e8e4ca66f5aefcb95fc0e14971b12499f53f9a08d8d9a83338d5a78265f6", "NotoSerifSC-ExtraLight"),
        }
        tested = set()
        for path in (ROOT / "Tools" / "Typography").rglob("*.ttf"):
            name = path.name
            if name not in expect:
                continue
            out = namespace_font(path.read_bytes())
            sha, family = expect[name]
            self.assertEqual(hashlib.sha256(out).hexdigest(), sha, name)
            names = names_of(font_tables(out)[b"name"][2])
            self.assertEqual(names[(3, 1, 0x0409, 6)].decode("utf-16-be"), "FolioUI" + family)
            tested.add(name)
        self.assertTrue({"DMSans.ttf", "Newsreader.ttf"}.issubset(tested), tested)
