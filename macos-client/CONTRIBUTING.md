# Contributing

Run `python3 scripts/test-public.py` first, and include your macOS version, CPU architecture, and microphone firmware version. For new hardware revisions or firmware versions, start with read-only identity and state verification; any write path must preserve pre-write backups, message correlation, full-group parameter restoration, and conflict checks.

When reporting issues, provide sanitized behavior descriptions and a minimal reproduction. Never commit Bluetooth addresses, real serial numbers, recordings, personal wallpapers, signing materials, or account credentials. Prefer offline tests for frame formats and state-machine boundaries; never run automated protocol experiments against real hardware without explicit user consent.
