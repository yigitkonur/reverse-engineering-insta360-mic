# E-Ink image and storage format

**evidence:** statically confirmed, derived

**scope:** processed type-2 panel data and type-3 metadata

**last checked:** 2026-07-19

## panel bitmap

**section evidence:** statically confirmed

the processed panel file has no header:

- 240 x 208 pixels, row major;
- four bits per pixel;
- two pixels per byte;
- left pixel in the high nibble;
- exactly 24,960 bytes;
- accepted indices `0, 1, 2, 3, 5, 6`.

rendering a factory resource with this layout produces upright artwork, which cross-checks width, height, orientation, row order, and nibble order. index `4` is not part of the recovered six-color path and is rejected.

the stock-style local preview RGB values recovered from the app are:

| index | preview RGB | logical color |
| ---: | --- | --- |
| 0 | `30, 30, 30` | black |
| 1 | `160, 160, 160` | white/neutral |
| 2 | `160, 160, 0` | yellow |
| 3 | `130, 20, 20` | red |
| 5 | `0, 80, 150` | blue |
| 6 | `50, 100, 70` | green |

these RGB values model the app's processed preview, not a colorimetric promise about reflective pigments.

## metadata and identity

**section evidence:** statically confirmed

the companion metadata file is a 240 x 240 PNG using the same six preview colors. its first 208 rows match the panel pixels. firmware reserves `0x7000` bytes for processed panel storage and `0x38000` bytes for metadata.

the 16-byte MD5 digest of the 24,960-byte panel bitmap is the wallpaper identifier. MD5 is used here as a stock content ID, not as a security claim. CRC-16/X-25 protects transfer data; local SHA-256 is audit evidence only.
