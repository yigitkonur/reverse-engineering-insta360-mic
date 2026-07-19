# receiver settings and timecode

**evidence:** statically confirmed, unverified

**scope:** recovered layouts; no physical receiver write

**last checked:** 2026-07-19

## RX Common `0x2000`

**section evidence:** statically confirmed

the seven-byte whole-group order is:

1. channel mode: stereo `0`, mono `1`, quadraphonic `2`, safety track `3`;
2. signed monitor volume, `-12..12` dB;
3. signed receiver gain, `-12..12` dB;
4. little-endian 16-bit monitor mask;
5. sync-camera-power Boolean;
6. receiver auto-power-off Boolean.

the monitor mask keeps receiver-owned attached-transmitter count in bits 0–3 and selected monitor slots in bits 4–15. a future editor must preserve the low nibble.

## RX Timecode `0x2007`

**section evidence:** statically confirmed

the 17-byte model contains enable state, main/online/sync flags, last-sync and mode bytes, a little-endian internal-time counter, frame-rate code, external connection state, external-time counter, and external frame rate. reset is a distinct zero-body group `0x2008`.

Insta360's [timecode guide](https://onlinemanual.insta360.com/micpro/en-us/operation-tutorial/function/timecode) documents N/A, L-IN, L-OUT, and A-OUT modes plus nine supported frame-rate choices. the [receiver Control Center guide](https://onlinemanual.insta360.com/micpro/en-us/camera/receiver-usage/control-center) documents channel modes, gains, monitoring, connection, and timecode entry points.

## physical status

**section evidence:** unverified

the layouts and whole-group app behavior are recovered, but live descriptor, GET, counter-preservation, acknowledgement, and SET behavior remain unverified. no receiver command path ships here.
