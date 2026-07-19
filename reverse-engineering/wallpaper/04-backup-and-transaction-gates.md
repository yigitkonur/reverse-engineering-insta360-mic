# backup and transaction gates

**evidence:** derived, unverified

**scope:** conditions required before any future physical upload

**last checked:** 2026-07-19

the safe shape is stricter than “keep the old PNG somewhere.” a backup must prove that it belongs to the same transmitter and the same fresh wallpaper inventory.

## backup evidence

**section evidence:** derived

a promotable backup requires:

- returned file type 3 and ID 0;
- complete bounded chunk assembly;
- per-chunk and whole-file CRC validation;
- one opaque 240 x 240 PNG using only the recovered six colors;
- top 208 rows packed into exactly 24,960 type-2 bytes;
- packed-bitmap MD5 present in the fresh ordered wallpaper inventory;
- SHA-256 hashes and a bundle fingerprint binding target identity, inventory, source manifest, and both reconstructed artifacts.

## future upload gates

**section evidence:** unverified

a future guarded client would need stock authorization, a fresh same-target backup, unchanged inventory, an absent proposed wallpaper ID, explicit approval for the exact hashes/file IDs/sizes, a durable one-shot permit, and a final commit guard immediately before the destructive phase.

automatic retries and automatic rollback remain forbidden. these gates are design evidence, not a claim that the physical wallpaper path is complete.
