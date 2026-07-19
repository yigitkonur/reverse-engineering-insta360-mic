# transmitter attribute schema

**evidence:** physically confirmed, statically confirmed

**scope:** two exact whole-group snapshots, 18 fields

**last checked:** 2026-07-19

## Common `0x1000` — 6 bytes

**section evidence:** physically confirmed

| offset | field | values |
| ---: | --- | --- |
| 0 | recording | off, on |
| 1 | mute | off, on |
| 2 | gain | signed dB, `-12..12` |
| 3 | noise reduction | off, weak, strong |
| 4 | pure vocals | off, on |
| 5 | tone | normal, full, bright |

## More `0x1012` — 12 bytes

**section evidence:** physically confirmed

| offset | field | values |
| ---: | --- | --- |
| 0 | 32-bit float recording | off, on |
| 1 | internal recording stereo | off, on |
| 2 | loop recording | off, on |
| 3 | recording file type | original, original + processed |
| 4 | low cut | off, on |
| 5 | auto gain | off, auto, dynamic |
| 6 | pickup direction | omni, front, front + back, super pointing |
| 7 | power-button mapping | record first, noise reduction first |
| 8 | button lock | off, on |
| 9 | vibration | off, on |
| 10 | LED | off, on |
| 11 | auto power-off | off, on |

these are complete composite values, not independent records. unknown enum bytes fail closed. the public planner changes one expected byte in a captured snapshot and returns no protocol command.
