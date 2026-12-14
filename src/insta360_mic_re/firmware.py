from __future__ import annotations

import hashlib
import lzma
import stat
import struct
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Any


AOTA_MAGIC = b"AOTA"
ACTIONS_MAGIC = b"ACTHHTCA"
SDFS_MAGIC = b"sdfs.bin\0\0\0\0"
XZ_MAGIC = b"\xfd7zXZ\x00"
MAX_INPUT_SIZE = 512 * 1024 * 1024
MAX_BLOCK_SIZE = 64 * 1024 * 1024
MAX_DEPTH = 8


class FirmwareFormatError(ValueError):
    """Raised when an offline firmware container is malformed or unsupported."""


def _u16(data: bytes, offset: int) -> int:
    try:
        return struct.unpack_from("<H", data, offset)[0]
    except struct.error as exc:
        raise FirmwareFormatError(f"truncated field at 0x{offset:x}") from exc


def _u32(data: bytes, offset: int) -> int:
    try:
        return struct.unpack_from("<I", data, offset)[0]
    except struct.error as exc:
        raise FirmwareFormatError(f"truncated field at 0x{offset:x}") from exc


def _text(data: bytes) -> str:
    return data.split(b"\0", 1)[0].decode("utf-8", "replace")


def _sum32(data: bytes) -> int:
    return sum(
        struct.unpack_from("<I", data, offset)[0]
        for offset in range(0, len(data) - 3, 4)
    ) & 0xFFFFFFFF


def _safe_name(name: str, context: str) -> None:
    if not name or Path(name).name != name or name in {".", ".."}:
        raise FirmwareFormatError(f"unsafe {context} entry name: {name!r}")


@dataclass(frozen=True)
class AotaEntry:
    name: str
    offset: int
    size: int
    flags: int
    checksum: int
    checksum_ok: bool


@dataclass(frozen=True)
class AotaArchive:
    version: str
    board: str
    header_size: int
    data_offset: int
    total_size: int
    header_checksum_ok: bool
    data_checksum_ok: bool
    entries: tuple[AotaEntry, ...]


@dataclass(frozen=True)
class ActionsChunk:
    offset: int
    flags: int
    packed_size: int
    unpacked_size: int
    sha256: str


@dataclass(frozen=True)
class ActionsImage:
    entry_point: int
    header_word_0c: int
    header_size: int
    raw_size: int
    expanded_size: int
    header_checksum_ok: bool
    payload_checksum_ok: bool
    chunks: tuple[ActionsChunk, ...]


@dataclass(frozen=True)
class SdfsEntry:
    name: str
    offset: int
    size: int
    metadata_0: int
    metadata_1: int
    tag: int
    tag_ok: bool


@dataclass(frozen=True)
class SdfsArchive:
    total_size: int
    directory_checksum_ok: bool
    data_checksum_ok: bool
    entries: tuple[SdfsEntry, ...]


def detect_format(data: bytes) -> str:
    for magic, name in (
        (AOTA_MAGIC, "aota"),
        (ACTIONS_MAGIC, "actions"),
        (SDFS_MAGIC, "sdfs"),
        (XZ_MAGIC, "xz"),
    ):
        if data.startswith(magic):
            return name
    return "unknown"


def parse_aota(data: bytes) -> AotaArchive:
    if not data.startswith(AOTA_MAGIC):
        raise FirmwareFormatError("not an AOTA archive")
    if len(data) < 0x400:
        raise FirmwareFormatError("AOTA archive is shorter than its fixed header")

    header_checksum = _u32(data, 0x04)
    header_size = _u16(data, 0x0A)
    entry_count = _u32(data, 0x0C)
    table_offset = _u16(data, 0x10)
    data_offset = _u16(data, 0x12)
    total_size = _u32(data, 0x14)
    data_checksum = _u32(data, 0x18)
    if not 0x20 <= header_size <= len(data):
        raise FirmwareFormatError("invalid AOTA header size")
    if not header_size <= data_offset <= len(data):
        raise FirmwareFormatError("invalid AOTA data offset")
    if total_size != len(data):
        raise FirmwareFormatError("AOTA size field does not match file size")
    table_end = table_offset + entry_count * 0x20
    if table_offset < 0x20 or table_end > header_size:
        raise FirmwareFormatError("AOTA entry table lies outside the header")

    entries: list[AotaEntry] = []
    ranges: list[tuple[int, int, str]] = []
    for index in range(entry_count):
        position = table_offset + index * 0x20
        name = _text(data[position : position + 16])
        _safe_name(name, "AOTA")
        offset, size, flags, checksum = struct.unpack_from("<IIII", data, position + 16)
        end = offset + size
        if offset < data_offset or end < offset or end > len(data):
            raise FirmwareFormatError(f"AOTA entry {name!r} lies outside the archive")
        payload = data[offset:end]
        ranges.append((offset, end, name))
        entries.append(
            AotaEntry(
                name,
                offset,
                size,
                flags,
                checksum,
                (zlib.crc32(payload) & 0xFFFFFFFF) == checksum,
            )
        )
    ordered = sorted(ranges)
    for previous, current in zip(ordered, ordered[1:]):
        if current[0] < previous[1]:
            raise FirmwareFormatError(
                f"AOTA entries {previous[2]!r} and {current[2]!r} overlap"
            )
    return AotaArchive(
        version=_text(data[0x40:0x60]),
        board=_text(data[0x60:0x80]),
        header_size=header_size,
        data_offset=data_offset,
        total_size=total_size,
        header_checksum_ok=(zlib.crc32(data[0x08:header_size]) & 0xFFFFFFFF)
        == header_checksum,
        data_checksum_ok=(zlib.crc32(data[data_offset:]) & 0xFFFFFFFF)
        == data_checksum,
        entries=tuple(entries),
    )


def _actions_parts(data: bytes) -> tuple[ActionsImage, bytes, tuple[bytes, ...]]:
    if not data.startswith(ACTIONS_MAGIC):
        raise FirmwareFormatError("not an Actions image")
    if len(data) < 0x28:
        raise FirmwareFormatError("Actions image is shorter than its fixed header")
    entry_point = _u32(data, 0x08)
    header_word_0c = _u32(data, 0x0C)
    raw_size = _u32(data, 0x18)
    payload_checksum = _u32(data, 0x1C)
    header_size = _u32(data, 0x24)
    if not 0x28 <= header_size <= len(data):
        raise FirmwareFormatError("invalid Actions header size")
    raw_end = header_size + raw_size
    if raw_end < header_size or raw_end > len(data):
        raise FirmwareFormatError("Actions raw payload lies outside the image")
    raw = data[header_size:raw_end]

    chunks: list[ActionsChunk] = []
    expanded_parts: list[bytes] = []
    expanded_size = 0
    position = raw_end
    while position < len(data):
        if position + 16 > len(data) or data[position : position + 4] != b"LZMA":
            raise FirmwareFormatError(f"invalid LZMA block header at 0x{position:x}")
        flags, packed_size, unpacked_size = struct.unpack_from("<III", data, position + 4)
        if unpacked_size > MAX_BLOCK_SIZE:
            raise FirmwareFormatError("refusing an implausibly large LZMA block")
        start = position + 16
        end = start + packed_size
        if end < start or end > len(data):
            raise FirmwareFormatError(f"truncated LZMA block at 0x{position:x}")
        packed = data[start:end]
        if not packed.startswith(XZ_MAGIC):
            raise FirmwareFormatError(f"LZMA block at 0x{position:x} is not XZ")
        try:
            expanded = lzma.decompress(packed, format=lzma.FORMAT_XZ)
        except lzma.LZMAError as exc:
            raise FirmwareFormatError(f"cannot decompress block at 0x{position:x}") from exc
        if len(expanded) != unpacked_size:
            raise FirmwareFormatError("expanded LZMA size mismatch")
        expanded_size += len(expanded)
        if expanded_size > MAX_INPUT_SIZE:
            raise FirmwareFormatError("expanded Actions image is too large")
        expanded_parts.append(expanded)
        chunks.append(
            ActionsChunk(
                position,
                flags,
                packed_size,
                unpacked_size,
                hashlib.sha256(expanded).hexdigest(),
            )
        )
        position = end

    header = bytearray(data[:header_size])
    stored_header_checksum = _u32(header, 0x20)
    struct.pack_into("<I", header, 0x20, 0)
    return (
        ActionsImage(
            entry_point,
            header_word_0c,
            header_size,
            raw_size,
            expanded_size,
            ((~_sum32(header)) & 0xFFFFFFFF) == stored_header_checksum,
            ((~_sum32(raw)) & 0xFFFFFFFF) == payload_checksum,
            tuple(chunks),
        ),
        raw,
        tuple(expanded_parts),
    )


def parse_actions(data: bytes) -> ActionsImage:
    return _actions_parts(data)[0]


def parse_sdfs(data: bytes) -> SdfsArchive:
    if not data.startswith(SDFS_MAGIC):
        raise FirmwareFormatError("not an SDFS archive")
    if len(data) < 0x20:
        raise FirmwareFormatError("SDFS archive is shorter than its fixed header")
    entry_count = _u32(data, 0x0C)
    total_size = _u32(data, 0x10)
    directory_checksum = _u32(data, 0x18)
    data_checksum = _u32(data, 0x1C)
    if total_size != len(data):
        raise FirmwareFormatError("SDFS size field does not match file size")
    directory_end = 0x20 + entry_count * 0x20
    if directory_end < 0x20 or directory_end > len(data):
        raise FirmwareFormatError("SDFS directory lies outside the archive")

    entries: list[SdfsEntry] = []
    ranges: list[tuple[int, int, str]] = []
    for index in range(entry_count):
        position = 0x20 + index * 0x20
        name = _text(data[position : position + 12])
        _safe_name(name, "SDFS")
        offset, size, metadata_0, metadata_1, tag = struct.unpack_from(
            "<IIIII", data, position + 12
        )
        end = offset + size
        if offset < directory_end or end < offset or end > len(data):
            raise FirmwareFormatError(f"SDFS entry {name!r} lies outside the archive")
        payload = data[offset:end]
        ranges.append((offset, end, name))
        entries.append(
            SdfsEntry(
                name,
                offset,
                size,
                metadata_0,
                metadata_1,
                tag,
                _sum32(payload) == tag,
            )
        )
    ordered = sorted(ranges)
    for previous, current in zip(ordered, ordered[1:]):
        if current[0] < previous[1]:
            raise FirmwareFormatError(
                f"SDFS entries {previous[2]!r} and {current[2]!r} overlap"
            )
    return SdfsArchive(
        total_size,
        _sum32(data[0x20:directory_end]) == directory_checksum,
        _sum32(data[directory_end:]) == data_checksum,
        tuple(entries),
    )


def _inspect_bytes(data: bytes, name: str, depth: int) -> dict[str, Any]:
    if depth > MAX_DEPTH:
        raise FirmwareFormatError("nested container depth exceeds safety limit")
    format_name = detect_format(data)
    report: dict[str, Any] = {
        "name": name,
        "format": format_name,
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }
    children: list[dict[str, Any]] = []
    if format_name == "aota":
        archive = parse_aota(data)
        report.update(
            version=archive.version,
            board=archive.board,
            header_checksum_ok=archive.header_checksum_ok,
            data_checksum_ok=archive.data_checksum_ok,
            entries=[
                {
                    "name": entry.name,
                    "offset": entry.offset,
                    "size": entry.size,
                    "checksum_ok": entry.checksum_ok,
                }
                for entry in archive.entries
            ],
        )
        for entry in archive.entries:
            child = data[entry.offset : entry.offset + entry.size]
            if detect_format(child) != "unknown":
                children.append(_inspect_bytes(child, entry.name, depth + 1))
    elif format_name == "actions":
        image, raw, expanded_parts = _actions_parts(data)
        report.update(
            entry_point=f"0x{image.entry_point:08x}",
            raw_size=image.raw_size,
            expanded_size=image.expanded_size,
            header_checksum_ok=image.header_checksum_ok,
            payload_checksum_ok=image.payload_checksum_ok,
            chunks=[
                {
                    "offset": chunk.offset,
                    "packed_size": chunk.packed_size,
                    "unpacked_size": chunk.unpacked_size,
                    "sha256": chunk.sha256,
                }
                for chunk in image.chunks
            ],
        )
        if detect_format(raw) != "unknown":
            children.append(_inspect_bytes(raw, "raw", depth + 1))
        if expanded_parts:
            joined = b"".join(expanded_parts)
            if len(expanded_parts) > 1 and detect_format(joined) != "unknown":
                children.append(_inspect_bytes(joined, "expanded", depth + 1))
            else:
                for index, part in enumerate(expanded_parts):
                    if detect_format(part) != "unknown":
                        children.append(
                            _inspect_bytes(part, f"expanded-{index}", depth + 1)
                        )
    elif format_name == "sdfs":
        archive = parse_sdfs(data)
        report.update(
            directory_checksum_ok=archive.directory_checksum_ok,
            data_checksum_ok=archive.data_checksum_ok,
            entries=[
                {
                    "name": entry.name,
                    "offset": entry.offset,
                    "size": entry.size,
                    "tag_ok": entry.tag_ok,
                }
                for entry in archive.entries
            ],
        )
        for entry in archive.entries:
            child = data[entry.offset : entry.offset + entry.size]
            if detect_format(child) != "unknown":
                children.append(_inspect_bytes(child, entry.name, depth + 1))
    elif format_name == "xz":
        try:
            expanded = lzma.decompress(data, format=lzma.FORMAT_XZ, memlimit=MAX_INPUT_SIZE)
        except lzma.LZMAError as exc:
            raise FirmwareFormatError("cannot decompress XZ input") from exc
        if len(expanded) > MAX_INPUT_SIZE:
            raise FirmwareFormatError("expanded XZ input is too large")
        report["expanded_size"] = len(expanded)
        if detect_format(expanded) != "unknown":
            children.append(_inspect_bytes(expanded, "expanded", depth + 1))
    if children:
        report["children"] = children
    return report


def inspect_path(path: Path) -> dict[str, Any]:
    expanded = path.expanduser()
    metadata = expanded.stat(follow_symlinks=False)
    if not stat.S_ISREG(metadata.st_mode):
        raise FirmwareFormatError("input must be a regular file")
    if metadata.st_size > MAX_INPUT_SIZE:
        raise FirmwareFormatError("input exceeds the 512 MiB safety limit")
    return _inspect_bytes(expanded.read_bytes(), expanded.name, 0)
