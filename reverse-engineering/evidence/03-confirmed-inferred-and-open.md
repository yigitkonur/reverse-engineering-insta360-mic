# confirmed, inferred, and still open

**evidence:** physically confirmed, statically confirmed, derived, inferred, unverified

**scope:** public claim ledger

**last checked:** 2026-12-14

each stable ID below is used by the README and detailed notes.

| claim id | claim | grade | status |
| --- | --- | --- | --- |
| EV-001 | the transmitter has a 240 x 208 six-color E-Ink display | physically confirmed | confirmed by official specs and image format |
| EV-002 | stock app control uses a custom BLE GATT service with separate notify and write FIFOs | physically confirmed | exact topology observed |
| EV-003 | application frames start `FE EF` and carry version, command, segmented sequence, length, and payload | physically confirmed | decoded from live responses |
| EV-004 | requests and responses correlate with a 16-bit message ID; responses add one status byte | physically confirmed | strict live correlation passed |
| EV-005 | the panel bitmap is 24,960 bytes of row-major 4-bpp indices, high nibble first | statically confirmed | factory resource renders upright |
| EV-006 | usable palette indices are `0, 1, 2, 3, 5, 6` | statically confirmed | app conversion and resource agree |
| EV-007 | a 240 x 240 PNG accompanies the panel bitmap as metadata | statically confirmed | app flow and physical manifest agree |
| EV-008 | bitmap MD5 is the 16-byte wallpaper identifier | statically confirmed | app request construction recovered |
| EV-009 | generic file chunks carry sequence, length, CRC-16/X-25, and at most 213 data bytes | statically confirmed | app and firmware agree |
| EV-010 | a current-wallpaper read requests type 2, ID 0 and returned type 3, ID 0 | physically confirmed | 17-byte manifest accepted |
| EV-011 | a complete physical wallpaper file stream has been reconstructed | unverified | no accepted `0x0031` chunk in this repo's physical runs yet (independently verified on FW 2.0.2.4 by MIT project `george-wyy/mic-pro-mac` using `0x0031` ACKs) |
| EV-012 | TX Common `0x1000` is a six-byte setting group | physically confirmed | one exact record decoded |
| EV-013 | TX More `0x1012` is a twelve-byte setting group | physically confirmed | one exact record decoded |
| EV-014 | vibration On to Off succeeded as one whole-group write with exact readback | physically confirmed | one SET, zero retries, zero rollback |
| EV-015 | the other 17 normal settings accept writes | unverified | schemas recovered; not physically mutated |
| EV-016 | Auto Clear uses requested group `0x1001` on this transmitter | unverified | physical response reported `0x0010` |
| EV-017 | wallpaper BEGIN can erase a type-specific storage region before END | statically confirmed | firmware control path recovered |
| EV-018 | CANCEL restores the previous wallpaper | unverified | no restoration path found; do not assume it |
| EV-019 | receiver HID settings and timecode layouts are correct on live macOS hardware | unverified | recovered from app; descriptor capture pending |
| EV-020 | official firmware is nested AOTA/ACTHHTCA with multi-chunk XZ/LZMA and SDFS resources | statically confirmed | checksums and containers validate across 1.0.0.0, 1.1.0.7, 2.0.2.4, and 2.2.0.4 |
| EV-021 | firmware replacement is required for wallpapers or normal settings | derived | false; stock application commands cover both |
| EV-022 | USB transmitter storage exposes WAV export rather than real-time USB audio | physically confirmed | mounted storage interface observed |
| EV-023 | paired TX exposes classic Bluetooth RFCOMM port 10 (`FE EF` control), port 11 (`AA 10` Tencent), and port 12 (SPP `0x1101` `FC EF FD`) | physically confirmed | SDP records observed; port 10 returned live `0x1009` and `0x100D` responses |
| EV-024 | RFCOMM port 12 `FC EF FD F1` streams 48 kHz / 96 kbps standard LC3 audio (3 × 10 ms 120-byte frames per 402-byte packet, CRC-16/X-25 protected) | physically confirmed | 89 live packets (267/267 LC3 frames) passed CRC-16/X-25 and decoded cleanly with `liblc3` at 48 kHz |
| EV-025 | RFCOMM port 12 `FC EF FD F3` exposes live read-only noise reduction (`0x05`) and battery telemetry (`0x13`) without BLE pairing mode | physically confirmed | live responses decoded on paired TX |
| EV-026 | firmware 2.x adds `0x1005` battery/power status, `0x1017` recording attributes, `0x1020` meeting mode, and wireless OGG recording export (`0x002A`/`0x101F`/`0x0035`/`0x0043`/`0x0038`) | statically confirmed | recovered from official FW 2.0.2.4/2.2.0.4 and independently validated by `george-wyy/mic-pro-mac` |

## the honest bottom line

**section evidence:** derived

the protocol surface is real, both BLE GATT and classic Bluetooth RFCOMM transports work on macOS, and direct 48 kHz LC3 Bluetooth audio streaming over RFCOMM port 12 (`FC EF FD F1`) is physically verified without requiring the receiver. physical authorization on port 10 (`0x100E`), complete wallpaper upload on this unit, and receiver USB HID capture remain the next verification steps.
