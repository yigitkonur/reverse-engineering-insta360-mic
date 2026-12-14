# Acknowledgements & Sources

This native macOS companion builds directly on the MIT-licensed open-source client:

- **[george-wyy/mic-pro-mac](https://github.com/george-wyy/mic-pro-mac)** (MIT License, Copyright (c) 2026 Mic Pro Mac contributors): menu bar app, edge dock, control panel, RFCOMM port 10 control, battery/charging telemetry, guarded wallpaper backup/upload/restore, wireless OGG & USB recording export, and local Agent CLI architecture.
- **[yigitkonur/reverse-engineering-insta360-mic](https://github.com/yigitkonur/reverse-engineering-insta360-mic)**: `FE EF` framing, 18-field TX attribute schema, 6-color E-Ink format, and the RFCOMM port 12 (`FC EF FD F1`) 48 kHz / 96 kbps LC3 audio stream decoding (`LC3AudioCodec.swift`, `LC3AudioSession.swift`), guarded 18-setting CLI (`SettingsController.swift`), and E-Ink text banner rendering.
- **[google/liblc3](https://github.com/google/liblc3)** (Apache-2.0, loaded dynamically at runtime via Homebrew when installed): 48 kHz / 10 ms LC3 audio decoding.

No vendor firmware, official APK binaries, official wallpapers, or private device identities are included. Insta360 and Mic Pro are trademarks of their respective owner.
