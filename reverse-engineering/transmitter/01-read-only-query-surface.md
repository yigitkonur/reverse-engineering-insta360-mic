# transmitter read-only query surface

**evidence:** physically confirmed, statically confirmed, unverified

**scope:** known GET paths and their physical status

**last checked:** 2026-07-19

## physically completed

**section evidence:** physically confirmed

- wallpaper information `0x1009`: one primary transmitter record and an ordered wallpaper-ID list;
- device attributes `0x1014`, group `0x1000`: one six-byte Common snapshot;
- device attributes `0x1014`, group `0x1012`: one twelve-byte More snapshot;
- current wallpaper `0x100B` followed by read-file begin `0x0030`: one exact 17-byte type-3, ID-0 manifest.

identity fields are fixed-width 16-byte UTF-8/NUL-padded values. decoders must validate the raw field and canonical decoded form together; a pretty display name is not enough.

## statically recovered

**section evidence:** statically confirmed

the application also exposes device information, battery/storage status, external-microphone state, and reported diagnostic counts. the `0x1013` body appears to contain a 16-byte device type, 16-byte serial, and a 16-bit count, followed optionally by counted subdevice records.

## not promoted yet

**section evidence:** unverified

the exact meaning and retention semantics of the reported diagnostic count are not physically established. the public tool does not request or expose event bodies.
