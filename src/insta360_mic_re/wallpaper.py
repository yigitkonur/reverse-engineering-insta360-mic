from __future__ import annotations

import hashlib
import io
from pathlib import Path
from typing import Literal, Sequence

from PIL import Image, ImageDraw, ImageEnhance, ImageFont, ImageOps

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
PALETTE_NAMES: dict[str, int] = {
    "black": 0,
    "white": 1,
    "yellow": 2,
    "red": 3,
    "blue": 5,
    "green": 6,
}
FitMode = Literal["contain", "cover"]
DitherMode = Literal["floyd-steinberg", "none"]
LabelPosition = Literal["bottom", "top"]


class WallpaperError(ValueError):
    """Raised when a local wallpaper artifact violates the recovered format."""


def _palette_rgb(name: str) -> tuple[int, int, int]:
    key = name.strip().lower()
    if key not in PALETTE_NAMES:
        raise WallpaperError(
            f"unsupported palette color {name!r}; choose from {', '.join(PALETTE_NAMES)}"
        )
    return PALETTE[PALETTE_NAMES[key]]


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


def _load_label_font(size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    for candidate in (
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    ):
        if Path(candidate).is_file():
            try:
                return ImageFont.truetype(candidate, size=size)
            except OSError:
                continue
    return ImageFont.load_default()


def _draw_label_banner(
    panel_image: Image.Image,
    label: str,
    *,
    position: LabelPosition,
    text_color: str,
    banner_color: str,
) -> Image.Image:
    cleaned = label.strip()
    if not cleaned:
        return panel_image
    if position not in {"bottom", "top"}:
        raise WallpaperError(f"unsupported label position: {position}")
    result = panel_image.copy()
    draw = ImageDraw.Draw(result)
    fg = _palette_rgb(text_color)
    bg = _palette_rgb(banner_color)
    font = _load_label_font(20)
    bbox = draw.textbbox((0, 0), cleaned, font=font)
    text_w = bbox[2] - bbox[0]
    text_h = bbox[3] - bbox[1]
    if text_w > WIDTH - 16:
        font = _load_label_font(15)
        bbox = draw.textbbox((0, 0), cleaned, font=font)
        text_w = bbox[2] - bbox[0]
        text_h = bbox[3] - bbox[1]
    bar_h = min(44, max(28, text_h + 12))
    bar_y0 = HEIGHT - bar_h if position == "bottom" else 0
    bar_y1 = bar_y0 + bar_h
    draw.rectangle([(0, bar_y0), (WIDTH, bar_y1)], fill=bg)
    text_x = max(6, (WIDTH - text_w) // 2 - bbox[0])
    text_y = bar_y0 + (bar_h - text_h) // 2 - bbox[1]
    draw.text((text_x, text_y), cleaned, fill=fg, font=font)
    return result


def _fit_image(
    image: Image.Image,
    fit: FitMode,
    *,
    background: str = "white",
    saturation: float = 1.0,
    label: str | None = None,
    label_position: LabelPosition = "bottom",
    label_color: str = "white",
    label_bg: str = "black",
) -> Image.Image:
    if not 0.0 <= saturation <= 2.0:
        raise WallpaperError("saturation must be between 0.0 and 2.0")
    bg_rgb = _palette_rgb(background)
    transposed = ImageOps.exif_transpose(image).convert("RGBA")
    backdrop = Image.new("RGBA", transposed.size, (*bg_rgb, 255))
    backdrop.alpha_composite(transposed)
    rgb = backdrop.convert("RGB")
    if fit == "cover":
        panel = ImageOps.fit(
            rgb, (WIDTH, HEIGHT), method=Image.Resampling.LANCZOS
        )
    elif fit == "contain":
        contained = ImageOps.contain(
            rgb, (WIDTH, HEIGHT), method=Image.Resampling.LANCZOS
        )
        panel = Image.new("RGB", (WIDTH, HEIGHT), bg_rgb)
        panel.paste(
            contained,
            ((WIDTH - contained.width) // 2, (HEIGHT - contained.height) // 2),
        )
    else:
        raise WallpaperError(f"unsupported fit mode: {fit}")
    if saturation != 1.0:
        panel = ImageEnhance.Color(panel).enhance(saturation)
    if label:
        panel = _draw_label_banner(
            panel,
            label,
            position=label_position,
            text_color=label_color,
            banner_color=label_bg,
        )
    canvas = Image.new("RGB", (WIDTH, META_HEIGHT), bg_rgb)
    canvas.paste(panel, (0, 0))
    return canvas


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
            if dither == "none" or y >= HEIGHT:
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
                if 0 <= target_x < WIDTH and 0 <= target_y < HEIGHT:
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
    background: str = "white",
    saturation: float = 1.0,
    label: str | None = None,
    label_position: LabelPosition = "bottom",
    label_color: str = "white",
    label_bg: str = "black",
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
            fitted = _fit_image(
                opened,
                fit,
                background=background,
                saturation=saturation,
                label=label,
                label_position=label_position,
                label_color=label_color,
                label_bg=label_bg,
            )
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
        "background": background,
        "saturation": saturation,
        "label": label,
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
