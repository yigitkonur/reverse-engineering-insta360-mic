# labels, refresh, and ghosting

**evidence:** statically confirmed, inferred, unverified

**scope:** appearance features around the wallpaper itself

**last checked:** 2026-07-19

## official behavior

**section evidence:** statically confirmed

Insta360's [E-Ink guide](https://onlinemanual.insta360.com/micpro/en-us/operation-tutorial/appearance/e-ink) says a normal refresh takes about 25 seconds and describes three visible stages: voltage balancing, ghost-clearing dithering, and imaging. it also distinguishes automatic ghost clearing from a user-triggered deep clear.

the guide says Auto Clear is enabled by default. after 15 days without a screen refresh, charging for ten minutes while not connected can trigger maintenance. that product behavior is separate from a normal wallpaper transfer.

## labels are image composition

**section evidence:** statically confirmed

the app draws label text, color, visibility, and position into the local 240 x 240 image before conversion. no separate label-setting device command was found. a compatible local renderer can therefore compose labels and still produce the same panel/metadata pair.

the original app font is vendor material and is not redistributed. a system-font substitute is only an approximation and should not be described as pixel-identical.

## separate refresh paths

**section evidence:** unverified

manual deep clear maps statically to `0x1010`, while Auto Clear appears as an attribute. neither operation is available in the public package. the unresolved `0x1001` versus `0x0010` group mismatch applies to Auto Clear and must not be confused with image refresh or deep clear.
