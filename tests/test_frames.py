from __future__ import annotations

import json
import struct

import pytest

from insta360_mic_re.cli import main
from insta360_mic_re.frames import (
    FileAssembler,
    FileChunk,
    FrameStreamDecoder,
    ProtocolError,
    SegmentFlag,
    SegmentReassembler,
    crc16_x25,
    decode_frame,
    parse_file_chunk,
    parse_file_manifest,
    parse_response,
)


def fixture_frame(command: int, sequence: int, segment: int, payload: bytes) -> bytes:
    packed_sequence = (segment << 14) | sequence
    return b"\xfe\xef" + struct.pack(
        "<BHHH", 1, command, packed_sequence, len(payload)
    ) + payload


def chunk_frame(sequence: int, data: bytes) -> bytes:
    payload = struct.pack("<IHH", sequence, len(data), crc16_x25(data)) + data
    return fixture_frame(0x0031, 0, 0, payload)


def test_decodes_single_frame() -> None:
    decoded = decode_frame(fixture_frame(0x1009, 7, 0, b"\x01\x00"))
    assert decoded.command == 0x1009
    assert decoded.sequence == 7
    assert decoded.segment is SegmentFlag.SINGLE
    assert decoded.payload == b"\x01\x00"


def test_rejects_wrong_magic_and_length() -> None:
    with pytest.raises(ProtocolError, match="header"):
        decode_frame(b"bad frame")
    with pytest.raises(ProtocolError, match="length"):
        decode_frame(fixture_frame(0x1009, 0, 0, b"x")[:-1])


def test_stream_preserves_partial_input_and_resynchronizes() -> None:
    raw = fixture_frame(0x0031, 2, 0, b"abc")
    decoder = FrameStreamDecoder()
    assert decoder.feed(b"noise" + raw[:5]) == []
    frames = decoder.feed(raw[5:])
    assert [frame.payload for frame in frames] == [b"abc"]
    assert decoder.pending_bytes == 0


def test_reassembles_contiguous_segments() -> None:
    reassembler = SegmentReassembler()
    assert reassembler.feed(decode_frame(fixture_frame(0x1009, 9, 1, b"a"))) is None
    assert reassembler.feed(decode_frame(fixture_frame(0x1009, 10, 2, b"b"))) is None
    result = reassembler.feed(decode_frame(fixture_frame(0x1009, 11, 3, b"c")))
    assert result is not None
    assert result.segment is SegmentFlag.SINGLE
    assert result.sequence == 9
    assert result.payload == b"abc"


def test_reassembler_rejects_noncontiguous_sequence() -> None:
    reassembler = SegmentReassembler()
    reassembler.feed(decode_frame(fixture_frame(0x1009, 1, 1, b"a")))
    with pytest.raises(ProtocolError, match="contiguous"):
        reassembler.feed(decode_frame(fixture_frame(0x1009, 3, 3, b"b")))


def test_parses_message_correlated_response() -> None:
    frame = decode_frame(fixture_frame(0x1009, 0, 0, struct.pack("<HB", 44, 0) + b"ok"))
    response = parse_response(frame)
    assert (response.message_id, response.status, response.body) == (44, 0, b"ok")


def test_crc16_x25_vector() -> None:
    assert crc16_x25(b"123456789") == 0x906E


def test_current_wallpaper_manifest_and_chunks_are_strict() -> None:
    first, second = b"wall", b"paper"
    complete = first + second
    body = b"\x03" + struct.pack(
        "<IIHHI", 0, len(complete), crc16_x25(complete), 2, 2
    )
    manifest = parse_file_manifest(body)
    assert (manifest.file_type, manifest.file_id, manifest.packet_count) == (3, 0, 2)
    assembler = FileAssembler(manifest)
    assert assembler.accept(parse_file_chunk(decode_frame(chunk_frame(1, second)), manifest))
    assert assembler.accept(parse_file_chunk(decode_frame(chunk_frame(0, first)), manifest))
    assert assembler.assembled() == complete


def test_file_assembler_rejects_conflicting_duplicate() -> None:
    data = b"x"
    body = b"\x03" + struct.pack("<IIHHI", 0, 1, crc16_x25(data), 1, 1)
    assembler = FileAssembler(parse_file_manifest(body))
    assert assembler.accept(FileChunk(0, data))
    assert not assembler.accept(FileChunk(0, data))
    with pytest.raises(ProtocolError, match="conflicting duplicate"):
        assembler.accept(FileChunk(0, b"y"))


def test_decode_cli_hides_payload_by_default(capsys: pytest.CaptureFixture[str]) -> None:
    raw = fixture_frame(0x1009, 7, 0, b"private bytes")
    assert main(["decode-frame", raw.hex()]) == 0
    report = json.loads(capsys.readouterr().out)
    assert report == {
        "command": "0x1009",
        "payload_bytes": 13,
        "segment": "SINGLE",
        "sequence": 7,
    }
