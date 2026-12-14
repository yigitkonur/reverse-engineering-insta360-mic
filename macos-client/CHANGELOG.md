# Changelog

## 0.8.0 public preview 2 · 2026-10-14

Moved release copy to the local release-assets directory and stopped bundling it with the public source. Added project overview and interactive demo entry points on the personal homepage. App functionality remains identical to preview 1.

## 0.8.0 public preview 1 · 2026-10-14

Clean export from the 0.8.0 hardware-tested source:

- Removed private development history, device serial numbers/addresses/BLE cache identifiers, absolute local paths, raw research notes, and personal media.
- Added explicit device configuration with fail-closed defaults when unconfigured; preserved address, name-suffix, and protocol-identity checks; prevented reusing stale BLE cache entries whose name does not match after switching configs.
- Moved runtime data to the user's own Application Support directory; added a separate bundle identifier and local code signing for the public release.
- Preserved device battery/charging telemetry, native edge dock/control panel, wallpaper backup/readback, recording export, and the local Agent CLI/bridge interface.
- Disabled Codex quota reading and experimental diagnostics/meeting mode by default. Removed bundled official app icons and screenshot crops, and hid missing wallpaper assets.
- Added offline public-preview checks for configuration, protocol state machines, and app builds.

Primary hardware verification covers a single TX unit running firmware 2.0.2.4; public configuration support does not claim verification across additional hardware revisions.
