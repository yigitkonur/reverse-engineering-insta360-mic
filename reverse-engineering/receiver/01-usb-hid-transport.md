# receiver USB HID transport

**evidence:** statically confirmed, unverified

**scope:** recovered Android USB path and pending macOS proof

**last checked:** 2026-07-19

## recovered discovery

**section evidence:** statically confirmed

the Android receiver service compares USB product names case-insensitively against five spellings:

- `Insta360 Mic RX`
- `Insta360 TRC RX`
- `Insta360 Mic pro`
- `Insta360 Mic pro RX`
- `Insta360 Mic Pro RX`

it selects a USB interface with class `3` (HID), one interrupt OUT endpoint, and one interrupt IN endpoint. a complete application frame is written in one transfer and counts as successful only when the full length is accepted. positive-length input packets go unchanged to the same FE EF stream decoder used by BLE.

the read loop requests at least 64 bytes and uses a 200 ms polling interval. no receiver-specific envelope or automatic retry was found.

## macOS uncertainty

**section evidence:** unverified

the physical receiver descriptor has not been captured on this Mac. it may expose report ID zero, a nonzero numbered report, or a lower-level USB layout that does not map cleanly to `IOHIDDeviceSetReport`.

until a read-only descriptor inventory and Common-then-Timecode GET complete, receiver writes stay out of scope. the public package contains no HID import or report builder.
