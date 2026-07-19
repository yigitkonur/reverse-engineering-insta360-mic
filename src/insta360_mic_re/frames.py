from __future__ import annotations

import struct
from dataclasses import dataclass
from enum import IntEnum


MAGIC = b"\xfe\xef"
HEADER_SIZE = 9
MAX_SEQUENCE = 0x3FFF
MAX_REASSEMBLED = 1024 * 1024
MAX_FILE_SIZE = 1024 * 1024
MAX_FILE_PACKETS = 32_768


class ProtocolError(ValueError):
    """Raised when captured protocol bytes violate the recovered format."""


class SegmentFlag(IntEnum):
    SINGLE = 0
    START = 1
    MIDDLE = 2
    END = 3


@dataclass(frozen=True)
class Frame:
    command: int
    sequence: int
    segment: SegmentFlag
    payload: bytes


@dataclass(frozen=True)
class Response:
    message_id: int
    status: int
    body: bytes


@dataclass(frozen=True)
class FileManifest:
    file_type: int
    file_id: int
    file_size: int
    checksum: int
    acknowledgement_interval: int
    packet_count: int


@dataclass(frozen=True)
class FileChunk:
    sequence: int
    data: bytes


def decode_frame(data: bytes) -> Frame:
    if len(data) < HEADER_SIZE or data[:2] != MAGIC:
        raise ProtocolError("invalid FE EF frame header")
    version, command, packed_sequence, payload_size = struct.unpack_from(
        "<BHHH", data, 2
    )
    if version != 1:
        raise ProtocolError(f"unsupported frame version: {version}")
    if len(data) != HEADER_SIZE + payload_size:
        raise ProtocolError("frame length does not match its payload field")
    try:
        segment = SegmentFlag(packed_sequence >> 14)
    except ValueError as exc:
        raise ProtocolError("invalid segment flag") from exc
    return Frame(
        command=command,
        sequence=packed_sequence & MAX_SEQUENCE,
        segment=segment,
        payload=data[HEADER_SIZE:],
    )


class FrameStreamDecoder:
    def __init__(self) -> None:
        self._buffer = bytearray()

    @property
    def pending_bytes(self) -> int:
        return len(self._buffer)

    def feed(self, data: bytes) -> list[Frame]:
        self._buffer.extend(data)
        frames: list[Frame] = []
        while True:
            if len(self._buffer) < HEADER_SIZE:
                break
            if self._buffer[:2] != MAGIC:
                offset = self._buffer.find(MAGIC, 1)
                if offset < 0:
                    del self._buffer[: len(self._buffer) - 1]
                    break
                del self._buffer[:offset]
                if len(self._buffer) < HEADER_SIZE:
                    break
            payload_size = struct.unpack_from("<H", self._buffer, 7)[0]
            frame_size = HEADER_SIZE + payload_size
            if len(self._buffer) < frame_size:
                break
            frames.append(decode_frame(bytes(self._buffer[:frame_size])))
            del self._buffer[:frame_size]
        return frames


class SegmentReassembler:
    def __init__(self) -> None:
        self._command: int | None = None
        self._first_sequence = 0
        self._next_sequence = 0
        self._payload = bytearray()

    def _clear(self) -> None:
        self._command = None
        self._first_sequence = 0
        self._next_sequence = 0
        self._payload.clear()

    def _check_size(self) -> None:
        if len(self._payload) > MAX_REASSEMBLED:
            self._clear()
            raise ProtocolError("fragmented payload exceeds the 1 MiB safety limit")

    def feed(self, frame: Frame) -> Frame | None:
        if frame.segment is SegmentFlag.SINGLE:
            if self._command is not None:
                self._clear()
                raise ProtocolError("single frame interrupted fragmented input")
            return frame
        if frame.segment is SegmentFlag.START:
            if self._command is not None:
                self._clear()
                raise ProtocolError("fragmented input restarted before completion")
            self._command = frame.command
            self._first_sequence = frame.sequence
            self._next_sequence = (frame.sequence + 1) & MAX_SEQUENCE
            self._payload.extend(frame.payload)
            self._check_size()
            return None
        if self._command is None:
            raise ProtocolError("middle/end fragment arrived without a start")
        if frame.command != self._command:
            self._clear()
            raise ProtocolError("fragment command changed before completion")
        if frame.sequence != self._next_sequence:
            self._clear()
            raise ProtocolError("fragment sequence is not contiguous")
        self._next_sequence = (frame.sequence + 1) & MAX_SEQUENCE
        self._payload.extend(frame.payload)
        self._check_size()
        if frame.segment is SegmentFlag.MIDDLE:
            return None
        result = Frame(
            frame.command,
            self._first_sequence,
            SegmentFlag.SINGLE,
            bytes(self._payload),
        )
        self._clear()
        return result


def parse_response(frame: Frame) -> Response:
    if len(frame.payload) < 3:
        raise ProtocolError("response lacks message ID and status")
    message_id, status = struct.unpack_from("<HB", frame.payload)
    return Response(message_id, status, frame.payload[3:])


def crc16_x25(data: bytes) -> int:
    checksum = 0xFFFF
    for value in data:
        checksum ^= value
        for _ in range(8):
            checksum = (checksum >> 1) ^ (
                0x8408 if checksum & 1 else 0
            )
    return checksum ^ 0xFFFF


def parse_file_manifest(body: bytes) -> FileManifest:
    if len(body) != 17:
        raise ProtocolError("file manifest must contain exactly 17 bytes")
    file_type = body[0]
    file_id, file_size, checksum, interval, packet_count = struct.unpack_from(
        "<IIHHI", body, 1
    )
    if file_type != 3:
        raise ProtocolError("current-wallpaper manifest must report file type 3")
    if file_id != 0:
        raise ProtocolError("current-wallpaper manifest must report file ID 0")
    if not 1 <= file_size <= MAX_FILE_SIZE:
        raise ProtocolError("manifest file size is outside the 1 MiB bound")
    if interval == 0:
        raise ProtocolError("manifest acknowledgement interval must be positive")
    if not 1 <= packet_count <= min(MAX_FILE_PACKETS, file_size):
        raise ProtocolError("manifest packet count is outside the safe bound")
    return FileManifest(file_type, file_id, file_size, checksum, interval, packet_count)


def parse_file_chunk(frame: Frame, manifest: FileManifest) -> FileChunk:
    if frame.command != 0x0031:
        raise ProtocolError("frame is not READ_FILE_DATA")
    if len(frame.payload) < 8:
        raise ProtocolError("file chunk is shorter than its header")
    sequence, declared_size, declared_checksum = struct.unpack_from(
        "<IHH", frame.payload
    )
    if sequence >= manifest.packet_count:
        raise ProtocolError("file chunk sequence is outside the manifest")
    data = frame.payload[8:]
    if len(data) != declared_size:
        raise ProtocolError("file chunk length does not match its header")
    if crc16_x25(data) != declared_checksum:
        raise ProtocolError("file chunk CRC-16/X-25 mismatch")
    return FileChunk(sequence, data)


class FileAssembler:
    def __init__(self, manifest: FileManifest) -> None:
        self.manifest = manifest
        self._chunks: dict[int, bytes] = {}

    def accept(self, chunk: FileChunk) -> bool:
        if not 0 <= chunk.sequence < self.manifest.packet_count:
            raise ProtocolError("file chunk sequence is outside the manifest")
        existing = self._chunks.get(chunk.sequence)
        if existing is not None:
            if existing != chunk.data:
                raise ProtocolError("conflicting duplicate file chunk")
            return False
        if sum(map(len, self._chunks.values())) + len(chunk.data) > self.manifest.file_size:
            raise ProtocolError("file chunks exceed the declared size")
        self._chunks[chunk.sequence] = bytes(chunk.data)
        return True

    def assembled(self) -> bytes:
        if len(self._chunks) != self.manifest.packet_count:
            raise ProtocolError("file is missing one or more chunks")
        try:
            result = b"".join(
                self._chunks[sequence]
                for sequence in range(self.manifest.packet_count)
            )
        except KeyError as exc:
            raise ProtocolError("file chunk sequence has a gap") from exc
        if len(result) != self.manifest.file_size:
            raise ProtocolError("assembled file size does not match the manifest")
        if crc16_x25(result) != self.manifest.checksum:
            raise ProtocolError("assembled file CRC-16/X-25 mismatch")
        return result
