from __future__ import annotations

import lzma
import json
import struct
import zlib
from pathlib import Path

import pytest

from insta360_mic_re.firmware import (
    FirmwareFormatError,
    detect_format,
    inspect_path,
    parse_actions,
    parse_aota,
    parse_sdfs,
)
from insta360_mic_re.cli import main


def sum32(data: bytes) -> int:
    return sum(
        struct.unpack_from("<I", data, offset)[0]
        for offset in range(0, len(data) - 3, 4)
    ) & 0xFFFFFFFF


def synthetic_aota(entries: list[tuple[str, bytes]]) -> bytes:
    header = bytearray(0x400)
    header[:4] = b"AOTA"
    struct.pack_into(
        "<HHIHH", header, 0x08, 0x0100, 0x0400, len(entries), 0x0200, 0x0400
    )
    header[0x40:0x48] = b"1.2.3.4\0"
    header[0x60:0x69] = b"TestBoard"
    payload = bytearray()
    for index, (name, content) in enumerate(entries):
        while len(payload) % 0x40:
            payload.append(0)
        offset = 0x400 + len(payload)
        position = 0x200 + index * 0x20
        header[position : position + 16] = name.encode().ljust(16, b"\0")
        struct.pack_into(
            "<IIII",
            header,
            position + 16,
            offset,
            len(content),
            0,
            zlib.crc32(content) & 0xFFFFFFFF,
        )
        payload.extend(content)
    image = header + payload
    struct.pack_into("<II", image, 0x14, len(image), zlib.crc32(payload) & 0xFFFFFFFF)
    struct.pack_into("<I", image, 0x04, zlib.crc32(image[0x08:0x400]) & 0xFFFFFFFF)
    return bytes(image)


def synthetic_actions(raw: bytes, expanded: bytes = b"") -> bytes:
    header = bytearray(0x200)
    header[:8] = b"ACTHHTCA"
    struct.pack_into("<III", header, 0x08, 0x13001235, 0x62, 0)
    struct.pack_into("<I", header, 0x18, len(raw))
    struct.pack_into("<I", header, 0x1C, (~sum32(raw)) & 0xFFFFFFFF)
    struct.pack_into("<I", header, 0x24, len(header))
    struct.pack_into("<I", header, 0x20, (~sum32(header)) & 0xFFFFFFFF)
    result = header + raw
    if expanded:
        packed = lzma.compress(expanded, format=lzma.FORMAT_XZ)
        result += b"LZMA" + struct.pack("<III", 0x10, len(packed), len(expanded)) + packed
    return bytes(result)


def synthetic_sdfs(name: str, content: bytes) -> bytes:
    offset = 0x40
    total = offset + len(content)
    result = bytearray(total)
    result[:12] = b"sdfs.bin\0\0\0\0"
    struct.pack_into("<II", result, 0x0C, 1, total)
    result[0x20:0x2C] = name.encode().ljust(12, b"\0")
    struct.pack_into("<IIIII", result, 0x2C, offset, len(content), 0, 0, sum32(content))
    result[offset:] = content
    struct.pack_into("<I", result, 0x18, sum32(result[0x20:0x40]))
    struct.pack_into("<I", result, 0x1C, sum32(result[0x40:]))
    return bytes(result)


def test_detects_supported_container_magic() -> None:
    assert detect_format(b"AOTA" + bytes(1020)) == "aota"
    assert detect_format(b"ACTHHTCA" + bytes(32)) == "actions"
    assert detect_format(b"sdfs.bin\0\0\0\0" + bytes(32)) == "sdfs"
    assert detect_format(b"\xfd7zXZ\x00" + bytes(32)) == "xz"
    assert detect_format(b"not firmware") == "unknown"


def test_rejects_truncated_aota() -> None:
    with pytest.raises(FirmwareFormatError, match="fixed header"):
        parse_aota(b"AOTA" + bytes(31))


def test_parses_aota_and_validates_checksums() -> None:
    archive = parse_aota(
        synthetic_aota([("ota.xml", b"<ota/>"), ("TEMP.bin", b"payload")])
    )
    assert archive.version == "1.2.3.4"
    assert archive.board == "TestBoard"
    assert archive.header_checksum_ok
    assert archive.data_checksum_ok
    assert all(entry.checksum_ok for entry in archive.entries)


def test_aota_entry_cannot_escape_archive() -> None:
    image = bytearray(synthetic_aota([("safe.bin", b"x")]))
    image[0x200:0x210] = b"../escape.bin\0\0\0"
    struct.pack_into("<I", image, 0x04, zlib.crc32(image[0x08:0x400]) & 0xFFFFFFFF)
    with pytest.raises(FirmwareFormatError, match="unsafe AOTA entry name"):
        parse_aota(bytes(image))


def test_expands_bounded_actions_xz_blocks() -> None:
    image = parse_actions(synthetic_actions(b"boot", b"expanded data"))
    assert image.raw_size == 4
    assert image.expanded_size == 13
    assert image.header_checksum_ok
    assert image.payload_checksum_ok
    assert len(image.chunks) == 1


def test_parses_sdfs_without_returning_asset_bytes() -> None:
    archive = parse_sdfs(synthetic_sdfs("asset.res", b"resource"))
    assert archive.entries[0].name == "asset.res"
    assert archive.entries[0].size == 8
    assert archive.entries[0].tag_ok
    assert archive.directory_checksum_ok
    assert archive.data_checksum_ok
    assert not hasattr(archive.entries[0], "data")


def test_inspect_path_reports_hash_and_nested_formats(tmp_path: Path) -> None:
    nested = synthetic_aota([("sdfs.bin", synthetic_sdfs("asset.res", b"resource"))])
    path = tmp_path / "firmware.dat"
    path.write_bytes(nested)
    report = inspect_path(path)
    assert report["format"] == "aota"
    assert report["size"] == len(nested)
    assert len(report["sha256"]) == 64
    assert report["children"][0]["format"] == "sdfs"


def test_cli_inspects_local_firmware(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    path = tmp_path / "firmware.dat"
    path.write_bytes(synthetic_aota([("ota.xml", b"<ota/>")]))
    assert main(["inspect-firmware", str(path)]) == 0
    report = json.loads(capsys.readouterr().out)
    assert report["format"] == "aota"


def test_inspect_path_joins_multi_chunk_actions_xz_container(tmp_path: Path) -> None:
    inner = synthetic_aota([("sdfs.bin", synthetic_sdfs("asset.res", b"resource"))])
    midpoint = len(inner) // 2
    header = bytearray(0x200)
    header[:8] = b"ACTHHTCA"
    raw = b"boot"
    struct.pack_into("<III", header, 0x08, 0x13001235, 0x62, 0)
    struct.pack_into("<I", header, 0x18, len(raw))
    struct.pack_into("<I", header, 0x1C, (~sum32(raw)) & 0xFFFFFFFF)
    struct.pack_into("<I", header, 0x24, len(header))
    struct.pack_into("<I", header, 0x20, (~sum32(header)) & 0xFFFFFFFF)
    actions = bytearray(header + raw)
    for part in (inner[:midpoint], inner[midpoint:]):
        packed = lzma.compress(part, format=lzma.FORMAT_XZ)
        actions += b"LZMA" + struct.pack("<III", 0x10, len(packed), len(part)) + packed
    outer = synthetic_aota([("TEMP.bin", bytes(actions))])
    path = tmp_path / "multi_chunk.bin"
    path.write_bytes(outer)
    report = inspect_path(path)
    temp_report = report["children"][0]
    assert temp_report["format"] == "actions"
    assert len(temp_report["chunks"]) == 2
    inner_report = temp_report["children"][0]
    assert inner_report["format"] == "aota"
    assert inner_report["children"][0]["format"] == "sdfs"
