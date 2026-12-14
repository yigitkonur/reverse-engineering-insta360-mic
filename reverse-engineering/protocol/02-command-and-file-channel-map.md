# command and file-channel map

**evidence:** physically confirmed, statically confirmed

**scope:** interoperability identifiers, not a live command client

**last checked:** 2026-12-14

| command | meaning | strongest evidence |
| ---: | --- | --- |
| `0x0020` | begin generic file transfer to device | statically confirmed |
| `0x0021` | file data and file-flow acknowledgement | statically confirmed |
| `0x0022` | finish file transfer to device | statically confirmed |
| `0x0023` | cancel/clean up a file transfer | statically confirmed |
| `0x002A` | paginated OGG internal recording list (FW 2.x) | statically confirmed |
| `0x0030` | begin generic file read | physically confirmed |
| `0x0031` | file-read data and client contiguous-sequence ACK | statically confirmed; physical stream pending here |
| `0x0032` | finish generic file read | statically confirmed |
| `0x0035` | begin OGG recording download (FW 2.x) | statically confirmed |
| `0x0038` | finish OGG recording download (FW 2.x) | statically confirmed |
| `0x0039` | device-initiated recording transfer abort/resume notice | statically confirmed |
| `0x0043` | OGG recording download data packet (FW 2.x) | statically confirmed |
| `0x1005` | get battery percentage and external-power state (FW 2.x) | statically confirmed |
| `0x1009` | get wallpaper information and canonical identity | physically confirmed |
| `0x100A` | ready/select wallpaper transfer target | statically confirmed |
| `0x100B` | select one current wallpaper | physically confirmed |
| `0x100D` | query physical-presence authorization state | physically confirmed |
| `0x100E` | inbound physical power-button confirmation event | physically confirmed |
| `0x100F` | set transmitter calendar time | statically confirmed; excluded |
| `0x1010` | manual E-Ink refresh | statically confirmed; excluded |
| `0x1013` | get reported diagnostic count | statically confirmed |
| `0x1014` | get device attributes (`0x1000` Common, `0x1012` More, `0x1017` Recording) | physically confirmed (`0x1000`, `0x1012`) |
| `0x1015` | set complete device-attribute group | physically confirmed once |
| `0x101F` | get single recording metadata entry (FW 2.x) | statically confirmed |
| `0x1020` | portable/meeting mode transition (FW 2.x) | statically confirmed |

## classic Bluetooth SPP channel (RFCOMM port 12)

**section evidence:** physically confirmed

RFCOMM port 12 (`0x1101`) uses `FE EF FD` (host → TX) and `FC EF FD` (TX → host) 8-byte headers (`magic:3 | cmd:u8 | flags:u16le | payload_len:u16le`):

- **`0xF3` (control & telemetry):** 6-byte payload `subcmd:u8 | field_type:u8 | value:u8 | 00 00 00`. confirmed live: `0x05` noise reduction (`0/1/2`), `0x13` battery percentage.
- **`0xF1` (48 kHz LC3 audio stream):** 394-byte payload (`402` bytes total) carrying `seq:u16le | crc16_x25:u16le | body_len:u16le (386) | 00 00 | 00 00` followed by three 128-byte subframes (`ts:u32le` stepping by `0x20`, `outer_len:u16le = 122`, `lc3_len:u16le = 120`, and 120 bytes of standard **48 kHz, 10 ms, 96 kbps LC3**). CRC-16/X-25 covers bytes `[16..402)`.

## Tencent / WorkBuddy channel (RFCOMM port 11)

**section evidence:** statically confirmed

RFCOMM port 11 carries `AA 10 | type:u8 | cmd:u8 | seq:u8 | 0x00 | payload_len:u16le | payload | crc16_ccitt_false:u16le`.

## file integrity

**section evidence:** statically confirmed

the file profile reserves eight payload bytes for sequence `u32le`, length `u16le`, and CRC-16/X-25 `u16le`. with a 221-byte application payload, each data packet carries at most 213 file bytes. the same CRC variant protects chunks, complete files, and RFCOMM port 12 `0xF1` audio packets; `123456789` produces `0x906e`.

destructive commands are named so captures can be recognized and avoided. the offline Python package has no builders for them.
