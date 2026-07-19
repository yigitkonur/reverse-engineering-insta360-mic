# current image readback

**evidence:** physically confirmed, statically confirmed, unverified

**scope:** selection, manifest, chunks, and reconstruction boundary

**last checked:** 2026-07-19

## observed start

**section evidence:** physically confirmed

the read-only sequence selected the current wallpaper with `GET_WALLPAPER` (`0x100B`), then issued `READ_FILE_BEGIN` (`0x0030`) for file type 2, ID 0. the transmitter returned one exact 17-byte manifest reporting actual type 3, ID 0.

that type mismatch is intentional stock behavior recovered from the Android downloader: the request selects the processed wallpaper key, while the returned current artifact is the metadata PNG.

## manifest layout

**section evidence:** statically confirmed

```text
type:u8 | id:u32le | size:u32le | whole_crc:u16le |
ack_interval:u16le | packet_count:u32le
```

`READ_FILE_DATA` (`0x0031`) then carries sequence `u32le`, data length `u16le`, chunk CRC-16/X-25 `u16le`, and data. a safe assembler accepts bounded out-of-order unique chunks, rejects conflicting duplicates, and exposes a result only after packet completeness, exact size, every chunk CRC, and whole-file CRC pass.

## still open

**section evidence:** unverified

the physical session ended at the validated manifest. no file-data chunk was accepted. notification ordering, acknowledgement cadence, complete PNG content, and reconstruction of the bitmap MD5 therefore remain unverified on hardware.

the public package can validate synthetic manifests and chunks offline. it cannot request or acknowledge a live transfer.
