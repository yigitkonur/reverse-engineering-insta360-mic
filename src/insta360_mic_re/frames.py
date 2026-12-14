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


def parse_file_chunk(
    frame: Frame, manifest: FileManifest, *, allow_zero_crc: bool = False
) -> FileChunk:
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
    if not (allow_zero_crc and declared_checksum == 0):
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

    def assembled(self, *, allow_zero_crc: bool = False) -> bytes:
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
        if not (allow_zero_crc and self.manifest.checksum == 0):
            if crc16_x25(result) != self.manifest.checksum:
                raise ProtocolError("assembled file CRC-16/X-25 mismatch")
        return result


SPP_RX_MAGIC = b"\xfc\xef\xfd"
SPP_HEADER_SIZE = 8
MAX_SPP_PAYLOAD = 4096
TENCENT_MAGIC = b"\xaa\x10"


@dataclass(frozen=True)
class SppPacket:
    command: int
    flags: int
    payload: bytes


@dataclass(frozen=True)
class Lc3AudioFrame:
    timestamp: int
    data: bytes


@dataclass(frozen=True)
class Lc3AudioPacket:
    sequence: int
    checksum: int
    frames: tuple[Lc3AudioFrame, ...]


@dataclass(frozen=True)
class SppControlValue:
    subcommand: int
    field_type: int
    value: int


@dataclass(frozen=True)
class BatteryStatus:
    percent: int
    battery_type: int
    power_connected: bool


@dataclass(frozen=True)
class RecordingAttributes:
    raw: bytes
    auto_delete_after_transfer: bool


@dataclass(frozen=True)
class TencentFrame:
    frame_type: int
    command: int
    sequence: int
    payload: bytes


def decode_spp_packet(data: bytes) -> SppPacket:
    if len(data) < SPP_HEADER_SIZE or data[:3] != SPP_RX_MAGIC:
        raise ProtocolError("invalid FC EF FD SPP header")
    command = data[3]
    flags, payload_len = struct.unpack_from("<HH", data, 4)
    if payload_len > MAX_SPP_PAYLOAD:
        raise ProtocolError("SPP payload exceeds safe bound")
    if len(data) != SPP_HEADER_SIZE + payload_len:
        raise ProtocolError("SPP packet length does not match its header")
    return SppPacket(command=command, flags=flags, payload=data[SPP_HEADER_SIZE:])


class SppStreamDecoder:
    def __init__(self) -> None:
        self._buffer = bytearray()

    @property
    def pending_bytes(self) -> int:
        return len(self._buffer)

    def feed(self, data: bytes) -> list[SppPacket]:
        self._buffer.extend(data)
        packets: list[SppPacket] = []
        while True:
            if len(self._buffer) < SPP_HEADER_SIZE:
                break
            if self._buffer[:3] != SPP_RX_MAGIC:
                offset = self._buffer.find(SPP_RX_MAGIC, 1)
                if offset < 0:
                    del self._buffer[: max(0, len(self._buffer) - 2)]
                    break
                del self._buffer[:offset]
                if len(self._buffer) < SPP_HEADER_SIZE:
                    break
            payload_len = struct.unpack_from("<H", self._buffer, 6)[0]
            if payload_len > MAX_SPP_PAYLOAD:
                del self._buffer[:1]
                continue
            total = SPP_HEADER_SIZE + payload_len
            if len(self._buffer) < total:
                break
            packets.append(decode_spp_packet(bytes(self._buffer[:total])))
            del self._buffer[:total]
        return packets


def parse_lc3_audio_packet(packet: SppPacket) -> Lc3AudioPacket:
    """Parse an RFCOMM port 12 0xF1 packet carrying 48 kHz / 10 ms LC3 frames."""
    if packet.command != 0xF1:
        raise ProtocolError("SPP packet is not 0xF1 LC3 audio")
    payload = packet.payload
    if len(payload) < 10:
        raise ProtocolError("0xF1 LC3 payload is shorter than its header")
    sequence, checksum, body_len = struct.unpack_from("<HHH", payload, 0)
    # CRC-16/X-25 covers payload[8 : 8 + body_len] (offset 16 in the outer packet).
    if 8 + body_len != len(payload):
        raise ProtocolError("0xF1 LC3 declared body length does not match payload")
    crc_region = payload[8 : 8 + body_len]
    if crc16_x25(crc_region) != checksum:
        raise ProtocolError("0xF1 LC3 CRC-16/X-25 mismatch")
    if body_len < 2 or crc_region[:2] != b"\x00\x00":
        raise ProtocolError("0xF1 LC3 subframe header prefix mismatch")
    frames: list[Lc3AudioFrame] = []
    cursor = 2
    while cursor < body_len:
        if cursor + 8 > body_len:
            raise ProtocolError("truncated 0xF1 LC3 subframe header")
        timestamp, outer_len, lc3_len = struct.unpack_from("<IHH", crc_region, cursor)
        if outer_len != lc3_len + 2 or not 1 <= lc3_len <= 400:
            raise ProtocolError("invalid 0xF1 LC3 subframe length")
        end = cursor + 8 + lc3_len
        if end > body_len:
            raise ProtocolError("truncated 0xF1 LC3 frame bytes")
        frames.append(Lc3AudioFrame(timestamp=timestamp, data=crc_region[cursor + 8 : end]))
        cursor = end
    if not frames:
        raise ProtocolError("0xF1 LC3 packet contained no frames")
    return Lc3AudioPacket(sequence=sequence, checksum=checksum, frames=tuple(frames))


def parse_spp_control(packet: SppPacket) -> SppControlValue:
    if packet.command != 0xF3 or len(packet.payload) != 6:
        raise ProtocolError("invalid 0xF3 SPP control packet")
    if packet.payload[3:] != b"\x00\x00\x00":
        raise ProtocolError("unexpected non-zero trailing bytes in 0xF3 packet")
    return SppControlValue(
        subcommand=packet.payload[0],
        field_type=packet.payload[1],
        value=packet.payload[2],
    )


def parse_battery_response(body: bytes) -> BatteryStatus:
    """Parse a 36-byte 0x1005 battery/charging response body (firmware 2.x)."""
    if len(body) != 36:
        raise ProtocolError("0x1005 battery body must contain exactly 36 bytes")
    percent, battery_type, power_type, reserved = body[32], body[33], body[34], body[35]
    if percent > 100 or battery_type != 1 or power_type > 1 or reserved != 0:
        raise ProtocolError("0x1005 battery fields out of recovered bounds")
    return BatteryStatus(
        percent=percent,
        battery_type=battery_type,
        power_connected=power_type == 1,
    )


def parse_recording_attrs(body: bytes) -> RecordingAttributes:
    """Parse a 55-byte 0x1014 group 0x1017 recording-attributes response body."""
    if len(body) != 55:
        raise ProtocolError("0x1017 recording attributes body must contain 55 bytes")
    group = struct.unpack_from("<H", body, 32)[0]
    if group != 0x1017 or body[-3:] != b"\x00\x00\x00":
        raise ProtocolError("invalid 0x1017 recording attributes header or trailer")
    values = body[34:52]
    return RecordingAttributes(
        raw=values,
        auto_delete_after_transfer=values[3] != 0,
    )


def crc16_ccitt_false(data: bytes) -> int:
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if (crc & 0x8000) else (crc << 1) & 0xFFFF
    return crc


def decode_tencent_frame(data: bytes) -> TencentFrame:
    if len(data) < 10 or data[:2] != TENCENT_MAGIC:
        raise ProtocolError("invalid AA 10 Tencent frame header")
    frame_type, command, sequence, reserved, payload_len = struct.unpack_from(
        "<BBBBH", data, 2
    )
    if reserved != 0 or len(data) != 10 + payload_len:
        raise ProtocolError("Tencent frame length or reserved byte mismatch")
    declared_crc = struct.unpack_from("<H", data, 8 + payload_len)[0]
    if crc16_ccitt_false(data[: 8 + payload_len]) != declared_crc:
        raise ProtocolError("Tencent frame CRC-16/CCITT-FALSE mismatch")
    return TencentFrame(
        frame_type=frame_type,
        command=command,
        sequence=sequence,
        payload=data[8 : 8 + payload_len],
    )
