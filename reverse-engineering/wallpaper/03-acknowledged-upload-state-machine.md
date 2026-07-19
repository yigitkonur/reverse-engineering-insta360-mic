# acknowledged upload state machine

**evidence:** statically confirmed, derived, unverified

**scope:** recovered behavior with no public transmitter

**last checked:** 2026-07-19

## recovered sequence

**section evidence:** statically confirmed

the stock app first prepares the selected target with `0x100A`, then transfers processed type 2 and metadata type 3 through the generic file channel:

1. BEGIN declares file type, file ID, total bytes, whole-file CRC-16/X-25, acknowledgement interval, and packet count.
2. DATA packets carry sequence, length, per-chunk CRC, and up to 213 bytes.
3. the client observes normal, resend, pause, or resume flow responses. normal scheduling is every tenth packet and after the final packet.
4. END closes the phase; CANCEL is a cleanup request after failure.

the processed bitmap phase comes before metadata. normal wallpaper upload does not require the separate manual-refresh command.

## destructive boundary

**section evidence:** statically confirmed

BEGIN erases the selected type-specific storage region. type-2 data is written progressively, and the final processed packet can finalize the entry and schedule the E-Ink worker before generic END completes. a timeout after BEGIN is therefore ambiguous: storage may already have changed.

CANCEL is not rollback. no restoration path was found, and the two file phases are not atomic.

## public status

**section evidence:** unverified

no complete wallpaper upload has been sent by this project. the public tool reports chunk counts, CRCs, acknowledgement checkpoints, and the destructive boundary without producing command frames, target identity, authorization state, or live-send permission.
