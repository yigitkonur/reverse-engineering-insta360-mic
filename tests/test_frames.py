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
    SppStreamDecoder,
    crc16_ccitt_false,
    crc16_x25,
    decode_frame,
    decode_spp_packet,
    decode_tencent_frame,
    parse_battery_response,
    parse_file_chunk,
    parse_file_manifest,
    parse_lc3_audio_packet,
    parse_recording_attrs,
    parse_response,
    parse_spp_control,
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


def synthetic_lc3_spp_packet(seq: int = 3) -> bytes:
    subframes = bytearray(b"\x00\x00")
    for idx in range(3):
        lc3 = bytes([idx + 1] * 120)
        subframes += struct.pack("<IHH", 0x1000 + idx * 0x20, 122, 120) + lc3
    crc = crc16_x25(bytes(subframes))
    payload = struct.pack("<HHHH", seq, crc, len(subframes), 0) + bytes(subframes)
    return b"\xfc\xef\xfd\xf1\xff\xff" + struct.pack("<H", len(payload)) + payload


def test_decodes_spp_lc3_audio_and_control_packets(capsys: pytest.CaptureFixture[str]) -> None:
    raw_f1 = synthetic_lc3_spp_packet(seq=7)
    raw_f3 = b"\xfc\xef\xfd\xf3\xff\x00\x06\x00\x13\x04\x2e\x00\x00\x00"
    decoder = SppStreamDecoder()
    assert decoder.feed(b"junk" + raw_f1[:10]) == []
    packets = decoder.feed(raw_f1[10:] + raw_f3)
    assert len(packets) == 2
    audio = parse_lc3_audio_packet(packets[0])
    assert audio.sequence == 7
    assert len(audio.frames) == 3
    assert [len(frame.data) for frame in audio.frames] == [120, 120, 120]
    assert [frame.timestamp for frame in audio.frames] == [0x1000, 0x1020, 0x1040]
    ctrl = parse_spp_control(packets[1])
    assert (ctrl.subcommand, ctrl.field_type, ctrl.value) == (0x13, 4, 0x2E)

    assert main(["decode-spp", raw_f1.hex()]) == 0
    cli_report = json.loads(capsys.readouterr().out)
    assert cli_report["lc3_audio"]["frame_count"] == 3
    assert "payload_hex" not in cli_report


def test_parses_v2_battery_recording_attrs_and_tencent_frame() -> None:
    battery = parse_battery_response(bytes(32) + bytes([88, 1, 1, 0]))
    assert (battery.percent, battery.battery_type, battery.power_connected) == (88, 1, True)

    rec_vals = bytearray(18)
    rec_vals[3] = 0
    attrs = parse_recording_attrs(bytes(32) + struct.pack("<H", 0x1017) + bytes(rec_vals) + b"\x00\x00\x00")
    assert len(attrs.raw) == 18
    assert attrs.auto_delete_after_transfer is False

    hdr = bytes([0xAA, 0x10, 4, 0x40, 0x31, 0, 0, 0])
    tencent_raw = hdr + struct.pack("<H", crc16_ccitt_false(hdr))
    frame = decode_tencent_frame(tencent_raw)
    assert (frame.frame_type, frame.command, frame.sequence, frame.payload) == (4, 0x40, 0x31, b"")


def test_file_chunk_zero_crc_requires_explicit_opt_in() -> None:
    data = b"abcd"
    manifest = parse_file_manifest(b"\x03" + struct.pack("<IIHHI", 0, 4, 0, 1, 1))
    zero_crc_frame = decode_frame(
        fixture_frame(0x0031, 0, 0, struct.pack("<IHH", 0, 4, 0) + data)
    )
    with pytest.raises(ProtocolError, match="CRC"):
        parse_file_chunk(zero_crc_frame, manifest)
    chunk = parse_file_chunk(zero_crc_frame, manifest, allow_zero_crc=True)
    assembler = FileAssembler(manifest)
    assembler.accept(chunk)
    assert assembler.assembled(allow_zero_crc=True) == data
