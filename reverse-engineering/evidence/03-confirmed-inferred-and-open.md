# confirmed, inferred, and still open

**evidence:** physically confirmed, statically confirmed, derived, inferred, unverified

**scope:** public claim ledger

**last checked:** 2026-07-19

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
| EV-011 | a complete physical wallpaper file stream has been reconstructed | unverified | no accepted `0x0031` chunk yet |
| EV-012 | TX Common `0x1000` is a six-byte setting group | physically confirmed | one exact record decoded |
| EV-013 | TX More `0x1012` is a twelve-byte setting group | physically confirmed | one exact record decoded |
| EV-014 | vibration On to Off succeeded as one whole-group write with exact readback | physically confirmed | one SET, zero retries, zero rollback |
| EV-015 | the other 17 normal settings accept writes | unverified | schemas recovered; not physically mutated |
| EV-016 | Auto Clear uses requested group `0x1001` on this transmitter | unverified | physical response reported `0x0010` |
| EV-017 | wallpaper BEGIN can erase a type-specific storage region before END | statically confirmed | firmware control path recovered |
| EV-018 | CANCEL restores the previous wallpaper | unverified | no restoration path found; do not assume it |
| EV-019 | receiver HID settings and timecode layouts are correct on live macOS hardware | unverified | recovered from app; descriptor capture pending |
| EV-020 | official firmware is nested AOTA/ACTHHTCA with XZ/LZMA and SDFS resources | statically confirmed | checksums and containers validate |
| EV-021 | firmware replacement is required for wallpapers or normal settings | derived | false; stock application commands cover both |
| EV-022 | USB transmitter storage exposes WAV export rather than real-time USB audio | physically confirmed | mounted storage interface observed |

## the honest bottom line

**section evidence:** derived

the protocol surface is real, the normal settings read is real, and one conservative setting write is real. the wallpaper format and transfer state machine are strongly recovered, but the final physical readback and first upload are still the edge of the map.
