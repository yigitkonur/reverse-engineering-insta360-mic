# Privacy & Device Control Boundaries

- Only connects to paired devices you explicitly configure, requiring both Bluetooth address and serial-suffix matches. Never auto-selects a device when configuration is missing or invalid.
- Codex account quota reading is disabled by default; when enabled, it reads only quota fields via the installed official CLI without reading auth files or sending model requests.
- The app performs no network listening, telemetry reporting, automatic transcription, or continuous background recording. Detecting the active macOS audio-input client name is state observation only; raw microphone audio is never captured by that check.
- Recordings, images, diagnostic logs, Bluetooth addresses, and serial numbers are stored in your local Application Support directory. Review logs and screenshots for personal information before sharing. Local Agent request files and exported data are scoped to the local user only.
- Wallpaper uploads require a full backup and readback verification first; downloading or copying recordings never deletes originals on the device. Bluetooth downloads are blocked while onboard recording is active.
- Firmware updates, device file deletion, arbitrary LED colors, and standalone motor control are outside the public feature scope. Experimental mode switches are disabled by default.
- Hardware verification covers only a single TX unit on firmware 2.0.2.4; additional devices and firmware versions require independent verification. Battery/charging fields do not distinguish charge-protection pauses; a full battery on external power reports as plugged in.

This public package is a clean export: private development history, raw research artifacts, recordings, wallpapers, account credentials, and signing materials are excluded from the release.
