# command and file-channel map

**evidence:** physically confirmed, statically confirmed

**scope:** interoperability identifiers, not a live command client

**last checked:** 2026-07-19

| command | meaning | strongest evidence |
| ---: | --- | --- |
| `0x0020` | begin generic file transfer to device | statically confirmed |
| `0x0021` | file data and file-flow acknowledgement | statically confirmed |
| `0x0022` | finish file transfer to device | statically confirmed |
| `0x0023` | cancel/clean up a file transfer | statically confirmed |
| `0x0030` | begin generic file read | physically confirmed |
| `0x0031` | file-read data | statically confirmed; physical stream pending |
| `0x0032` | finish generic file read | statically confirmed |
| `0x1009` | get wallpaper information | physically confirmed |
| `0x100A` | ready/select wallpaper transfer target | statically confirmed |
| `0x100B` | select one current wallpaper | physically confirmed |
| `0x100F` | set transmitter calendar time | statically confirmed; excluded |
| `0x1010` | manual E-Ink refresh | statically confirmed; excluded |
| `0x1013` | get reported diagnostic count | statically confirmed |
| `0x1014` | get device attributes | physically confirmed |
| `0x1015` | set complete device-attribute group | physically confirmed once |

## file integrity

**section evidence:** statically confirmed

the file profile reserves eight payload bytes for sequence `u32le`, length `u16le`, and CRC-16/X-25 `u16le`. with a 221-byte application payload, each data packet carries at most 213 file bytes. the same CRC variant protects chunks and complete files; `123456789` produces `0x906e`.

destructive commands are named so captures can be recognized and avoided. the public package has no builders for them.
