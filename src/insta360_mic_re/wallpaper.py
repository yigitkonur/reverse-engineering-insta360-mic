from __future__ import annotations

import hashlib
import io
from pathlib import Path
from typing import Literal, Sequence

from PIL import Image, ImageOps

from .frames import crc16_x25


WIDTH = 240
HEIGHT = 208
META_HEIGHT = 240
PACKED_SIZE = WIDTH * HEIGHT // 2
MAX_METADATA_SIZE = 0x38000
PALETTE: dict[int, tuple[int, int, int]] = {
    0: (30, 30, 30),
    1: (160, 160, 160),
    2: (160, 160, 0),
    3: (130, 20, 20),
    5: (0, 80, 150),
    6: (50, 100, 70),
}
FitMode = Literal["contain", "cover"]
DitherMode = Literal["floyd-steinberg", "none"]


class WallpaperError(ValueError):
    """Raised when a local wallpaper artifact violates the recovered format."""


def _nearest_palette_index(rgb: Sequence[float]) -> int:
    red, green, blue = rgb
    return min(
        PALETTE,
        key=lambda index: (
            (red - PALETTE[index][0]) ** 2
            + (green - PALETTE[index][1]) ** 2
            + (blue - PALETTE[index][2]) ** 2
        ),
    )


def _fit_image(image: Image.Image, fit: FitMode) -> Image.Image:
    transposed = ImageOps.exif_transpose(image).convert("RGBA")
    white = Image.new("RGBA", transposed.size, "white")
    white.alpha_composite(transposed)
    rgb = white.convert("RGB")
    if fit == "cover":
        return ImageOps.fit(
            rgb, (WIDTH, META_HEIGHT), method=Image.Resampling.LANCZOS
        )
    if fit == "contain":
        contained = ImageOps.contain(
            rgb, (WIDTH, META_HEIGHT), method=Image.Resampling.LANCZOS
        )
        canvas = Image.new("RGB", (WIDTH, META_HEIGHT), "white")
        canvas.paste(
            contained,
            ((WIDTH - contained.width) // 2, (META_HEIGHT - contained.height) // 2),
        )
        return canvas
    raise WallpaperError(f"unsupported fit mode: {fit}")


def quantize(image: Image.Image, dither: DitherMode) -> list[int]:
    if image.size != (WIDTH, META_HEIGHT):
        raise WallpaperError(
            f"wallpaper must be {WIDTH}x{META_HEIGHT}, got {image.width}x{image.height}"
        )
    if dither not in {"floyd-steinberg", "none"}:
        raise WallpaperError(f"unsupported dither mode: {dither}")
    raw = image.convert("RGB").tobytes()
    pixels = [
        list(raw[offset : offset + 3]) for offset in range(0, len(raw), 3)
    ]
    indices: list[int] = []
    for y in range(META_HEIGHT):
        for x in range(WIDTH):
            position = y * WIDTH + x
            old = pixels[position]
            index = _nearest_palette_index(old)
            indices.append(index)
            if dither == "none":
                continue
            chosen = PALETTE[index]
            error = [old[channel] - chosen[channel] for channel in range(3)]
            for dx, dy, weight in (
                (1, 0, 7 / 16),
                (-1, 1, 3 / 16),
                (0, 1, 5 / 16),
                (1, 1, 1 / 16),
            ):
                target_x, target_y = x + dx, y + dy
                if 0 <= target_x < WIDTH and 0 <= target_y < META_HEIGHT:
                    target = pixels[target_y * WIDTH + target_x]
                    for channel in range(3):
                        target[channel] = min(
                            255,
                            max(0, target[channel] + error[channel] * weight),
                        )
    return indices


def pack_indices(indices: Sequence[int]) -> bytes:
    if len(indices) != WIDTH * HEIGHT:
        raise WallpaperError(f"expected {WIDTH * HEIGHT} panel pixels")
    invalid = sorted(set(indices) - set(PALETTE))
    if invalid:
        raise WallpaperError(f"unsupported palette indices: {invalid}")
    return bytes(
        (indices[offset] << 4) | indices[offset + 1]
        for offset in range(0, len(indices), 2)
    )


def unpack_indices(data: bytes) -> list[int]:
    if len(data) != PACKED_SIZE:
        raise WallpaperError(
            f"packed wallpaper must be {PACKED_SIZE} bytes, got {len(data)}"
        )
    indices = [value for byte in data for value in (byte >> 4, byte & 0x0F)]
    invalid = sorted(set(indices) - set(PALETTE))
    if invalid:
        raise WallpaperError(f"packed wallpaper has unsupported palette indices: {invalid}")
    return indices


def _palette_image(indices: Sequence[int], height: int) -> Image.Image:
    if len(indices) != WIDTH * height:
        raise WallpaperError(f"expected {WIDTH * height} palette pixels")
    invalid = sorted(set(indices) - set(PALETTE))
    if invalid:
        raise WallpaperError(f"unsupported palette indices: {invalid}")
    image = Image.new("RGB", (WIDTH, height))
    image.putdata([PALETTE[index] for index in indices])
    return image


def prepare_wallpaper(
    source: Path,
    panel: Path,
    metadata: Path,
    *,
    fit: FitMode = "contain",
    dither: DitherMode = "floyd-steinberg",
) -> dict[str, object]:
    destinations = (panel.expanduser(), metadata.expanduser())
    if destinations[0] == destinations[1]:
        raise WallpaperError("panel and metadata outputs must differ")
    for destination in destinations:
        if destination.exists():
            raise FileExistsError(f"refusing to overwrite existing output: {destination}")
    try:
        with Image.open(source.expanduser()) as opened:
            if opened.width * opened.height > 50_000_000:
                raise WallpaperError("input exceeds the 50-megapixel safety limit")
            fitted = _fit_image(opened, fit)
    except WallpaperError:
        raise
    except (OSError, ValueError) as exc:
        raise WallpaperError(f"cannot read image {source}: {exc}") from exc

    metadata_indices = quantize(fitted, dither)
    panel_data = pack_indices(metadata_indices[: WIDTH * HEIGHT])
    for destination in destinations:
        destination.parent.mkdir(parents=True, exist_ok=True)
    try:
        with destinations[0].open("xb") as output:
            output.write(panel_data)
        with destinations[1].open("xb") as output:
            _palette_image(metadata_indices, META_HEIGHT).save(output, format="PNG")
    except Exception:
        for destination in destinations:
            destination.unlink(missing_ok=True)
        raise
    return {
        "width": WIDTH,
        "height": HEIGHT,
        "metadata_width": WIDTH,
        "metadata_height": META_HEIGHT,
        "packed_bytes": len(panel_data),
        "wallpaper_id": hashlib.md5(
            panel_data, usedforsecurity=False
        ).hexdigest(),
        "sha256": hashlib.sha256(panel_data).hexdigest(),
        "fit": fit,
        "dither": dither,
        "palette_index_counts": {
            str(index): metadata_indices[: WIDTH * HEIGHT].count(index)
            for index in PALETTE
        },
        "device_contacted": False,
        "executable": False,
    }


def _validate_metadata(data: bytes, panel_indices: list[int]) -> None:
    if not 1 <= len(data) <= MAX_METADATA_SIZE:
        raise WallpaperError("metadata PNG size is outside the recovered bound")
    try:
        with Image.open(io.BytesIO(data)) as image:
            if image.format != "PNG" or image.size != (WIDTH, META_HEIGHT):
                raise WallpaperError("metadata must be a 240x240 PNG")
            raw = image.convert("RGB").tobytes()
    except WallpaperError:
        raise
    except (OSError, ValueError) as exc:
        raise WallpaperError("cannot decode metadata PNG") from exc
    pixels = list(zip(raw[0::3], raw[1::3], raw[2::3], strict=True))
    palette_colors = set(PALETTE.values())
    if any(pixel not in palette_colors for pixel in pixels):
        raise WallpaperError("metadata contains colors outside the recovered palette")
    expected = [PALETTE[index] for index in panel_indices]
    if pixels[: WIDTH * HEIGHT] != expected:
        raise WallpaperError("metadata does not match the packed panel image")


def _file_plan(
    data: bytes, *, file_type: int, chunk_size: int, ack_every: int
) -> dict[str, object]:
    chunks = max(1, (len(data) + chunk_size - 1) // chunk_size)
    checkpoints = list(range(ack_every - 1, chunks, ack_every))
    if chunks - 1 not in checkpoints:
        checkpoints.append(chunks - 1)
    return {
        "file_type": file_type,
        "bytes": len(data),
        "crc16_x25": crc16_x25(data),
        "chunk_bytes": chunk_size,
        "chunks": chunks,
        "ack_every": ack_every,
        "acknowledgement_checkpoints": checkpoints,
    }


def plan_transfer(
    panel: bytes,
    metadata: bytes,
    *,
    chunk_size: int = 213,
    ack_every: int = 10,
) -> dict[str, object]:
    if not 1 <= chunk_size <= 213:
        raise WallpaperError("chunk size must be between 1 and 213")
    if ack_every <= 0:
        raise WallpaperError("acknowledgement interval must be positive")
    panel_indices = unpack_indices(panel)
    _validate_metadata(metadata, panel_indices)
    return {
        "format": "insta360-mic-re-wallpaper-plan-v1",
        "offline_only": True,
        "device_contacted": False,
        "executable": False,
        "wallpaper_id": hashlib.md5(panel, usedforsecurity=False).hexdigest(),
        "destructive_boundary": (
            "a live BEGIN may erase the selected storage region; this offline plan "
            "cannot invoke it"
        ),
        "processed_bitmap": _file_plan(
            panel, file_type=2, chunk_size=chunk_size, ack_every=ack_every
        ),
        "metadata_png": _file_plan(
            metadata, file_type=3, chunk_size=chunk_size, ack_every=ack_every
        ),
    }
