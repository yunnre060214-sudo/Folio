"""Isolate bundled Open Font License fonts from user-imported PostScript names.

Only the pinned, standalone TrueType fonts are supported. Preserve the original
notices and immutable glyph/layout tables; do not run a font optimizer.
"""
from array import array
import struct
import sys


_PREFIX = b"FolioUI"
_CHECKSUM_MAGIC = 0xB1B0AFBA
_FAMILY_NAME_IDS = {1, 3, 4, 16, 18, 21}
_POSTSCRIPT_NAME_IDS = {6, 20, 25}


def _checksum(data):
    values = array("I")
    if values.itemsize != 4:
        raise RuntimeError("Expected 32-bit native unsigned integers")
    values.frombytes(data)
    if sys.byteorder == "little":
        values.byteswap()
    return sum(values) & 0xFFFFFFFF


def _pad(data):
    return data + b"\0" * (-len(data) % 4)


def _tables(data):
    if len(data) < 12 or data[:4] != b"\0\1\0\0":
        raise ValueError("Expected a standalone TrueType sfnt")
    count, = struct.unpack_from(">H", data, 4)
    end = 12 + 16 * count
    if end > len(data):
        raise ValueError("Truncated sfnt directory")
    tables = {}
    intervals = []
    for offset in range(12, end, 16):
        tag, _, start, length = struct.unpack_from(">4sIII", data, offset)
        if start < end or start % 4 or start + length > len(data) or tag in tables:
            raise ValueError("Malformed sfnt table")
        tables[tag] = data[start:start + length]
        intervals.append((start, start + length))
    intervals.sort()
    if any(left[1] > right[0] for left, right in zip(intervals, intervals[1:])):
        raise ValueError("Overlapping sfnt tables")
    if not {b"head", b"name", b"glyf", b"fvar"}.issubset(tables) or len(tables[b"head"]) < 54:
        raise ValueError("Expected a variable TrueType font")
    return tables


def _instances(data):
    if len(data) < 16:
        raise ValueError("Truncated fvar header")
    major, minor, start, reserved, axes, axis_size, faces, face_size = struct.unpack_from(">8H", data)
    face_start = start + axes * axis_size
    mandatory = 4 + 4 * axes
    if ((major, minor) != (1, 0) or reserved != 2 or start < 16 or axis_size < 20
            or face_size not in (mandatory, mandatory + 2) or face_start + faces * face_size > len(data)):
        raise ValueError("Malformed fvar")
    if face_size == mandatory:
        return set()
    result = {struct.unpack_from(">H", data, face_start + i * face_size + mandatory)[0] for i in range(faces)}
    result.discard(0xFFFF)
    if any(name_id < 256 for name_id in result):
        raise ValueError("Unexpected fvar instance PostScript name ID")
    return result


def _names(data, instance_ids):
    if len(data) < 6:
        raise ValueError("Truncated name table")
    fmt, count, storage = struct.unpack_from(">3H", data)
    if fmt != 0 or not 6 + 12 * count <= storage <= len(data):
        raise ValueError("Expected a valid format 0 name table")
    records = []
    strings = bytearray()
    offsets = {}
    found_ps = set()
    for pos in range(6, 6 + 12 * count, 12):
        platform, encoding, language, name_id, length, start = struct.unpack_from(">6H", data, pos)
        left = storage + start
        right = left + length
        if right > len(data):
            raise ValueError("Truncated name string")
        raw = data[left:right]
        is_postscript = name_id in _POSTSCRIPT_NAME_IDS or name_id in instance_ids
        if is_postscript or name_id in _FAMILY_NAME_IDS:
            prefix = _PREFIX if is_postscript else _PREFIX + b" "
            if (platform, encoding) == (1, 0):
                codec = "mac_roman"
                value = raw.decode(codec)
            elif (platform, encoding) in {(3, 1), (3, 10)} or platform == 0:
                codec = "utf-16-be"
                value = raw.decode(codec)
            else:
                raise ValueError("Unsupported name encoding")
            if value.startswith(_PREFIX.decode("ascii")):
                raise ValueError("Typeface is already namespaced")
            if is_postscript:
                # OpenType name ID 6 and named instance PS names are limited to
                # printable ASCII excluding [](){}<>/% and whitespace.
                forbidden = "[](){}<>/%"
                if (not value or len(value) + len(prefix) > 63
                        or any(not 33 <= ord(c) <= 126 or c in forbidden for c in value)):
                    raise ValueError("Invalid or over-long PostScript name")
                found_ps.add(name_id)
            raw = prefix.decode("ascii").encode(codec) + raw
        if raw not in offsets:
            offsets[raw] = len(strings)
            strings.extend(raw)
        if max(len(raw), offsets[raw]) > 0xFFFF:
            raise ValueError("Names exceed format 0 offsets")
        records.append(struct.pack(">6H", platform, encoding, language,
                                   name_id, len(raw), offsets[raw]))
    if not ({6, 25} | instance_ids).issubset(found_ps):
        raise ValueError("Missing base or variable-instance PostScript names")
    start = 6 + 12 * len(records)
    return struct.pack(">3H", 0, len(records), start) + b"".join(records) + strings


def namespace_font(data: bytes) -> bytes:
    """Return an isolated font, preserving all raw tables except name/head/DSIG."""
    tables = _tables(data)
    tables[b"name"] = _names(tables[b"name"], _instances(tables[b"fvar"]))
    raw_head = tables[b"head"]
    tables[b"head"] = raw_head[:8] + b"\0" * 4 + raw_head[12:]
    # A signature over the previous file is no longer valid.
    tables.pop(b"DSIG", None)

    count = len(tables)
    exponent = count.bit_length() - 1
    search_range = 16 << exponent
    header = struct.pack(">4s4H", b"\0\1\0\0", count, search_range, exponent, count * 16 - search_range)
    directory = bytearray()
    body = bytearray()
    start = len(header) + count * 16
    for tag, table in sorted(tables.items()):
        offset = start + len(body)
        padded = _pad(table)
        directory += struct.pack(">4sIII", tag, _checksum(padded), offset, len(table))
        if tag == b"head":
            head_offset = offset
        body += padded
    result = bytearray(header + directory) + body
    struct.pack_into(">I", result, head_offset + 8,
                     (_CHECKSUM_MAGIC - _checksum(result)) & 0xFFFFFFFF)
    return bytes(result)
