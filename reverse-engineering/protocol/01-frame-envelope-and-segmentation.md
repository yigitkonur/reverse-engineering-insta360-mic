# frame envelope and segmentation

**evidence:** physically confirmed, statically confirmed, derived

**scope:** decode-only application framing

**last checked:** 2026-07-19

## envelope

**section evidence:** physically confirmed

```text
FE EF | version:u8 | command:u16le | segment_sequence:u16le |
payload_len:u16le | payload
```

version is `1`. the low 14 bits of `segment_sequence` carry the sequence, and the high two bits mean single, start, middle, or end. the envelope has no checksum; file transfers add their own CRCs inside the payload.

## correlation

**section evidence:** physically confirmed

normal requests prefix their command body with a little-endian 16-bit message ID. normal responses echo that ID, then add a one-byte status before the response body. strict correlation requires command, message ID, status, segment completion, and exact body shape—not just a packet arriving around the right time.

## stream and fragments

**section evidence:** derived

BLE notification callbacks can split or combine frames. the offline decoder searches for magic, waits for the declared length, and preserves incomplete bytes. the reassembler requires one START, contiguous sequences with an unchanged command, zero or more MIDDLE fragments, and one END. assembled payloads are capped at 1 MiB.

there is deliberately no public encoder. synthetic tests build local fixtures with `struct.pack`; the installed tool only decodes bytes the user already has.
