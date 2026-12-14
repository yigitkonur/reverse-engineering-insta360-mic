# Mic Pro macOS Client

Native macOS companion app (menu bar, edge dock, `⌃⌥M` control panel) and local Agent CLI (`./micpro`) for the **Insta360 Mic Pro**.

Built directly on the MIT-licensed [george-wyy/mic-pro-mac](https://github.com/george-wyy/mic-pro-mac) (see [LICENSE](LICENSE) and [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md)) and extended with our reverse-engineered **48 kHz / 96 kbps LC3 Bluetooth HD audio engine**, full 18-setting guarded CLI, one-command Port 10 physical authorization, and E-Ink text banner rendering.

## What It Does

- **48 kHz LC3 HD Bluetooth Audio (no receiver needed):** Opens RFCOMM port 12 (SPP `0x1101`), wakes Insta360 Direct Connect (`FC EF FD F1`), validates `CRC-16/X-25`, and decodes **48 kHz / 96 kbps standard LC3** via dynamically loaded `liblc3` — bypassing macOS's 16 kHz HFP cap and routing through the transmitter's NPU AI noise-reduction pipeline (`smicspp.adt`). Supports 48 kHz WAV recording (`lc3-record`) and real-time CoreAudio playback/routing (`lc3-monitor`).
- **Guarded 18-Setting Control & Physical Auth (`Port 10`):** Full read (`settings-get`), read-before-write whole-group mutation with commit-guard & postflight readback (`settings-set`), and one-command `0x100E` physical power-button authorization (`authorize`).
- **E-Ink Wallpaper Studio & Safe Upload:** Render 240×208 visible-panel 6-color dithered wallpapers with saturation boost and customizable text banners (`wallpaper-render`), full verified current-wallpaper backup (`wallpaper-backup`), guarded upload (`wallpaper-upload`), and verified restore (`wallpaper-restore`).
- **Device Telemetry & Recordings:** Live battery/charging (`0x1005`), macOS audio capture tracking, wireless OGG recording list/download (`0x002A`/`0x101F`/`0x0035`/`0x0043`), USB WAV/OGG export, haptic/LED cues, and Mac/phone handoff.

## Build & Configure

```sh
brew install liblc3                  # Optional at build time; enables 48 kHz LC3 decoding at runtime
python3 scripts/test-public.py       # Offline Swift test suites + full-source typecheck
python3 scripts/setup-local-signing.py
./build.sh
open 'build/Mic Pro Probe.app'
```

Pair your Mic Pro in macOS Bluetooth Settings first, then save your local runtime config (stored outside git at `~/Library/Application Support/MicProMac/config.json` with `0600` permissions):

```sh
python3 scripts/configure-device.py --list
python3 scripts/configure-device.py --address AA:BB:CC:DD:EE:01 --suffix TEST01
```

Restart the app after configuring.

## CLI Examples (`./micpro`)

```sh
# Status (battery, audio routing, LC3 48 kHz engine, cached TX settings)
./micpro status

# 48 kHz LC3 HD Bluetooth recording & live monitoring (Port 12, no Port 10 auth required)
./micpro lc3-status
./micpro lc3-record --seconds 5 --out /tmp/mic-48khz.wav
./micpro lc3-record --seconds 10 --monitor --out /tmp/mic-48khz.wav
./micpro lc3-monitor --subaction start
./micpro lc3-monitor --subaction stop

# Physical authorization on Port 10 (press TX power button once when prompted)
./micpro authorize --timeout 90

# Read & guarded-write all 18 TX settings
./micpro settings-get
./micpro settings-set --group tx_common --field noise_reduction --value strong
./micpro settings-set --group tx_more --field vibration --value on

# E-Ink Wallpaper rendering, backup, upload, restore
./micpro wallpaper-render --image ./logo.png --out /tmp/eink.png --fit contain --saturation 1.3 --label "MIC PRO • 48kHz" --label-color yellow --label-bg black
./micpro wallpaper-backup
./micpro wallpaper-upload --image /tmp/eink.png --backup ~/Library/Application\ Support/MicProMac/backups/<backup-dir>
./micpro wallpaper-restore --backup ~/Library/Application\ Support/MicProMac/backups/<backup-dir>

# Recordings & cues
./micpro recordings-list
./micpro recordings-list --transport usb
./micpro vibrate
./micpro blink --duration 2
```
