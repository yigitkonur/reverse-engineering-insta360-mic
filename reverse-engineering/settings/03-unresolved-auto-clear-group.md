# the unresolved Auto Clear group

**evidence:** physically confirmed, statically confirmed, unverified

**scope:** `0x1001` request versus `0x0010` response

**last checked:** 2026-07-19

## what the app says

**section evidence:** statically confirmed

the official Android application maps Auto Clear Ghosting to a one-byte Boolean attribute named `WALLPAPER_AUTO_REFRESH`, requested as group `0x1001`. it uses the normal attribute GET/SET family rather than the file-transfer channel.

## what the transmitter returned

**section evidence:** physically confirmed

a read-only attempt requested `0x1001`. the response reported physical group code `0x0010`. the strict parser rejected the mismatch, stopped the sequence, and issued no SET.

## current rule

**section evidence:** unverified

`0x0010` is not silently aliased to `0x1001`. possible explanations include an app mapping difference, a version-specific wire code, a response-layout misunderstanding, or another attribute family. a second capture or stronger independent evidence is required.

the public schema therefore contains 18 settings, not 19. Auto Clear remains documentation-only, and the offline planner cannot select either disputed group.
