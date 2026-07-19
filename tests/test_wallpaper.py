from __future__ import annotations

import json
from pathlib import Path

import pytest
from PIL import Image

from insta360_mic_re.cli import main
from insta360_mic_re.wallpaper import (
    PACKED_SIZE,
    WallpaperError,
    pack_indices,
    plan_transfer,
    prepare_wallpaper,
    unpack_indices,
)


def test_pack_round_trip_and_nibble_order() -> None:
    indices = [0, 1] * (240 * 208 // 2)
    packed = pack_indices(indices)
    assert len(packed) == PACKED_SIZE == 24_960
    assert packed[0] == 0x01
    assert unpack_indices(packed) == indices


def test_rejects_unrecognized_palette_index() -> None:
    with pytest.raises(WallpaperError, match="unsupported palette"):
        pack_indices([4] * (240 * 208))


def test_preparation_is_local_and_non_overwriting(tmp_path: Path) -> None:
    source = tmp_path / "source.png"
    panel = tmp_path / "panel.eink"
    metadata = tmp_path / "metadata.png"
    Image.new("RGB", (240, 240), (30, 30, 30)).save(source)
    result = prepare_wallpaper(source, panel, metadata, dither="none")
    assert result["device_contacted"] is False
    assert result["executable"] is False
    assert result["packed_bytes"] == 24_960
    assert len(result["wallpaper_id"]) == 32
    assert panel.stat().st_size == 24_960
    assert Image.open(metadata).size == (240, 240)
    with pytest.raises(FileExistsError):
        prepare_wallpaper(source, panel, tmp_path / "metadata-2.png")


def test_transfer_plan_has_no_frames_or_send_permission(tmp_path: Path) -> None:
    source = tmp_path / "source.png"
    panel = tmp_path / "panel.eink"
    metadata = tmp_path / "metadata.png"
    Image.new("RGB", (240, 240), (30, 30, 30)).save(source)
    prepare_wallpaper(source, panel, metadata, dither="none")
    plan = plan_transfer(panel.read_bytes(), metadata.read_bytes())
    assert plan["executable"] is False
    assert plan["device_contacted"] is False
    assert plan["processed_bitmap"]["chunks"] == 118
    assert plan["processed_bitmap"]["file_type"] == 2
    assert plan["metadata_png"]["file_type"] == 3
    serialized = json.dumps(plan).lower()
    assert "frame" not in serialized
    assert "send" not in serialized
    assert "authorization" not in serialized


def test_transfer_plan_rejects_metadata_that_does_not_match_panel(tmp_path: Path) -> None:
    metadata = tmp_path / "metadata.png"
    Image.new("RGB", (240, 240), (160, 160, 160)).save(metadata)
    with pytest.raises(WallpaperError, match="does not match"):
        plan_transfer(bytes(PACKED_SIZE), metadata.read_bytes())


def test_prepare_cli_reports_offline_result(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    source = tmp_path / "source.png"
    panel = tmp_path / "panel.eink"
    metadata = tmp_path / "metadata.png"
    Image.new("RGB", (240, 240), (30, 30, 30)).save(source)
    assert main(
        [
            "prepare-wallpaper",
            str(source),
            str(panel),
            str(metadata),
            "--dither",
            "none",
        ]
    ) == 0
    report = json.loads(capsys.readouterr().out)
    assert report["device_contacted"] is False
    assert report["executable"] is False
