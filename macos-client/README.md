# swift-mic-pro

**Stop letting macOS nerf your Insta360 Mic Pro into a 2004 Xbox Live headset.**

Out of the box, pairing an Insta360 Mic Pro straight to a Mac over Bluetooth is rough: macOS slams it down to **16 kHz mono HFP** (straight-up tin-can phone call audio), bypasses the mic's built-in **NPU AI noise reduction**, gives you zero desktop controls, hides battery/charging details, and Insta360's own manual literally tells you *"no, you can't tweak mic settings or export files wirelessly on a computer — go grab your 1.75 GB phone app."*

Nah. We're not doing that.

`swift-mic-pro` is a native macOS menu bar app, auto-hiding edge dock, `⌃⌥M` control center, and local CLI (`./micpro`) that unlocks the real hardware sitting on your shirt — **no receiver dongle, no cloud, no vendor SDK, no bloated phone app.**

> **Huge props & MIT License respect:** This repo is a private fork of the legendary MIT-licensed **[george-wyy/mic-pro-mac](https://github.com/george-wyy/mic-pro-mac)** with 100% of upstream's commit history (`81c17b7..a45ef9f`) and tags (`v0.8.0-preview.1`, `v0.8.0-preview.2`) kept intact (`upstream` remote preserved, kept as an independent private repo only because GitHub blocks private network forks of public repos). Original MIT copyright and license terms live untouched in [LICENSE](LICENSE) and full credit is in [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md). Deep protocol teardowns live in [yigitkonur/reverse-engineering-insta360-mic](https://github.com/yigitkonur/reverse-engineering-insta360-mic).

---

## Why This Thing Slaps (Full Feature & Benefit Breakdown)

### 1. Receiver-Free **48 kHz / 96 kbps LC3** HD Bluetooth Audio + Real AI Noise Reduction
- **The stock L:** Standard macOS Bluetooth HFP caps you at **16 kHz** and routes through `smiccall.adt` — meaning **zero** NPU AI noise reduction. To get 48 kHz, you normally had to carry and plug in the USB-C Receiver (RX).
- **The unlock:** We cracked RFCOMM Port 12 (`FC EF FD F1` — Insta360's camera Direct Connect pipe). It streams 3 × 10 ms **48 kHz standard LC3** frames per 402-byte packet (CRC-16/X-25 checked) straight through `smicspp.adt`, which turns on the transmitter's **full NPU AI noise-reduction DSP**.
- **What you get:** **3× the bandwidth** of macOS HFP, crispy AI-cleaned vocals, direct 48 kHz WAV recording (`./micpro lc3-record`), live low-latency CoreAudio monitoring (`./micpro lc3-monitor`), and a native **macOS 14.2+ Core Audio Process Tap Virtual Microphone** (`Insta360 Mic Pro 48 kHz HD`) that Zoom, Google Meet, Chrome, Discord, and OBS can select directly — zero receiver dongle, zero BlackHole, zero third-party kernel drivers. Dynamically loads Homebrew `liblc3` at runtime via `dlopen`.

### 2. Full Desktop E-Ink Studio + Safe-As-Hell Live Wallpaper Uploads
- **The stock L:** You can't touch the 1.22" 240×208 6-color Spectra E-Ink screen from macOS at all — phone app only. And raw protocol hacking is spicy because a live `BEGIN` erases display storage before the transfer finishes (no built-in rollback).
- **The unlock:** Native macOS **Wallpaper Editor & Library** plus CLI (`wallpaper-render`, `wallpaper-backup`, `wallpaper-upload`, `wallpaper-restore`):
  - Exact **240×208 visible-panel framing** (fixes the sneaky 32px bottom-crop trap on 240×240 metadata PNGs).
  - Saturation boost (makes washed-out 6-color E-Ink actually pop) + Floyd-Steinberg dithering.
  - **Razor-sharp zero-speckle text banners** (`deviceRGB` rendering, top or bottom) — slap your handle, `"ON AIR"`, `"48kHz"`, or custom status badges straight onto your mic.
  - **Mandatory backup-first safety gate:** Refuses to touch the E-Ink screen until a complete, CRC-checked, palette-verified, MD5-matched backup of your current wallpaper is saved on disk. After upload, reads the whole thing back to verify, and supports one-command restore.

### 3. All 18 Transmitter Settings Controllable From Mac (Without Killing Your Audio!)
- **The stock L:** Insta360 says no desktop controls. Even BLE forced you to triple-press the power button into pairing mode and nuke your Bluetooth audio connection.
- **The unlock:** Speaks `FE EF` straight over **RFCOMM Port 10** while your mic stays connected to macOS:
  - One-command hardware presence check (`./micpro authorize` — respects the physical power-button tap `0x100E`, never bypasses security).
  - Read every single TX Common (`0x1000`) & TX More (`0x1012`) field in clean JSON (`./micpro settings-get`).
  - Mutate any of the **18 settings** (`gain_db -12..+12`, `noise_reduction`, `pure_vocals`, `tone`, `sound_direction` [omni/front/front+back/super-pointing], `auto_gain`, `low_cut`, `bit_32_float`, `internal_record_stereo`, `loop_recording`, `record_file_type`, `vibration`, `led`, `disable_buttons`, `auto_power_off`, `recording`, `mute`, `power_button`) via an **8-step read-before-write whole-group commit guard** — zero clobbered peer bytes, zero blind retries, full readback verification.

### 4. Real Battery, Charging, Mic-Hijack Detection & Power Analytics
- **The stock L:** macOS gives you a vague cached battery percentage and zero clue whether the mic is actually charging, whether 32-bit float internal recording is quietly burning battery, or which random Mac app is hogging your mic input.
- **The unlock:** Native menu bar icon + floating auto-hide **Edge Dock** + global **`⌃⌥M` Control Panel** + **Power Dashboard**:
  - Live device battery & external power state (`0x1005`) — knows the difference between *Charging*, *Power connected (100%)*, and *Not charging*.
  - Real-time **active mic capture detector** (macOS 14.2+ CoreAudio): names the exact app(s) currently pulling audio from your mic.
  - Clean drain-rate tracking segmented by actual mode (*Bluetooth idle*, *Mic in use*, *Recording*), automatically filtering out charging sessions, file transfers, and setting writes so your numbers aren't junk.

### 5. Independent Input / Output Audio Routing (Save Your AirPods!)
- **The stock L:** Pairing a Bluetooth mic often drags macOS output into busted mono headset audio.
- **The unlock:** Switch **Input** and **Output** devices independently right from the menu bar popover or Edge Dock. Keep your music/calls crisp on speakers or AirPods while the Mic Pro handles capture.

### 6. Wireless Bluetooth WAV→OGG Export (Originals Preserved)
- **The stock L:** Insta360's docs swear wireless recording export doesn't exist on Mac.
- **The unlock:** Firmware 2.2+ supports both onboard WAV listing (`0x002A type=1` + `0x1035`) and live on-device WAV→OGG transcode streaming (`0x0035`/`0x0043`/`0x0038`) over Bluetooth LE GATT (with automatic Classic Bluetooth audio restore afterwards) plus meeting OGG export directly over Port 10:
  - Lists & pulls finished internal OGG recordings over Bluetooth with packet CRC-16 + OGG page CRC-32 validation, auto-resume (up to 8×), and a **mandatory `0x1017` auto-delete=OFF safety check** before AND after download so your originals are never nuked.
  - Plug TX in over USB-C? Browse and copy 32-bit float WAV/OGG files with streaming SHA-256 verification, live progress, cancel support, and zero writes to the mic's drive.

### 7. Tactile Haptic Buzz & LED Blink (Turn Your Mic Into a Wearable Notifier)
- Fire a subtle vibration on your collar (`./micpro vibrate`) or timed LED blink (`./micpro blink --duration 2`) right from scripts, CI hooks, or AI agents — safely implemented by toggling and restoring settings with verified readback so your config never drifts.

### 8. Local AI-Agent & Automation CLI (`./micpro`) — Zero Open Ports
- Every single capability is scriptable via `./micpro` returning clean JSON over private local IPC files (`~/Library/Application Support/MicProMac/logs/agent/`, `0700`/`0600`). No open TCP/HTTP sockets, no cloud relay, plug-and-play for Claude/Codex/Gemini agents, Raycast, Shortcuts, or Stream Deck.

### 9. 100% English UI + Clean Mac ↔ Phone Handoff + Zero Bloat
- Every single Chinese string across all 41 upstream files (windows, popovers, alerts, Info.plist prompts, logs, tests, docs) is translated into clean, native macOS English (0 CJK left anywhere).
- One-click `handoff-to-phone` / `return-to-mac` pauses Mac polling and drops Bluetooth cleanly without unpairing.
- Pure Swift/AppKit, locally signed with your own self-generated keychain cert, zero third-party Swift deps, zero vendor binaries, zero serial numbers or MAC addresses ever touching git.

---

## Quick Start (Build & Run in ~60s)

Needs macOS (Apple Silicon / macOS 14.2+ for active app capture detection), Xcode Command Line Tools, and Python 3.

```sh
# 1. Grab liblc3 so the 48 kHz Bluetooth audio engine kicks in at runtime
brew install liblc3

# 2. Run all 12 offline Swift test suites + full-source typecheck (touches zero hardware)
python3 scripts/test-public.py

# 3. Generate your own local code-signing cert (stays in gitignored .signing/) & build
python3 scripts/setup-local-signing.py
./build.sh
open 'build/Mic Pro Probe.app'
```

Grant Bluetooth permission on first launch. The app refuses to touch any random mic until you explicitly bind yours:

```sh
# Pair your Mic Pro in macOS Bluetooth Settings first, then:
python3 scripts/configure-device.py --list
python3 scripts/configure-device.py --address AA:BB:CC:DD:EE:01 --suffix TEST01
```

Config lands in `~/Library/Application Support/MicProMac/config.json` (`0600`, completely outside git). Restart the app and you're live.

---

## CLI Cheat Sheet (`./micpro`)

```sh
# Live status (battery, charging, audio routing, 48 kHz LC3 engine, cached TX settings)
./micpro status

# 48 kHz / 96 kbps LC3 HD Bluetooth recording & live monitor (Port 12 — no Port 10 auth needed!)
./micpro lc3-status
./micpro lc3-record --seconds 5 --out /tmp/mic-48khz.wav
./micpro lc3-record --seconds 10 --monitor --out /tmp/mic-48khz.wav
./micpro lc3-monitor --subaction start
./micpro lc3-monitor --subaction stop

# One-time physical auth on Port 10 (tap TX power button once when listening)
./micpro authorize --timeout 90

# Read & safely mutate any of the 18 TX settings
./micpro settings-get
./micpro settings-set --group tx_common --field noise_reduction --value strong
./micpro settings-set --group tx_common --field gain_db --value 0
./micpro settings-set --group tx_more --field sound_direction --value super_pointing
./micpro settings-set --group tx_more --field vibration --value on

# E-Ink Studio: render labeled 6-color PNG -> backup current -> upload -> restore if needed
./micpro wallpaper-render --image ./logo.png --out /tmp/eink.png --fit contain --saturation 1.3 --label "ON AIR • 48kHz" --label-color yellow --label-bg black
./micpro wallpaper-backup
./micpro wallpaper-upload --image /tmp/eink.png --backup ~/Library/Application\ Support/MicProMac/backups/<backup-dir>
./micpro wallpaper-restore --backup ~/Library/Application\ Support/MicProMac/backups/<backup-dir>

# Recordings (wireless Bluetooth OGG or USB 32-bit float WAV/OGG)
./micpro recordings-list
./micpro recordings-list --transport usb
./micpro recordings-download --file-id <id-from-list> --transport bluetooth

# Wearable cues & device handoff
./micpro vibrate
./micpro blink --duration 2
./micpro handoff-to-phone
./micpro return-to-mac
```

---

## Safety & Reality Check (No Cap)

- **No firmware flashing / OTA / DFU / format / delete:** None of that exists here. Your recordings and firmware stay untouched.
- **No blind retries:** Every write transaction validates identity, checks commit guards, sends once, and verifies readback.
- **What's hardware-verified vs still guarded:**
  - `48 kHz / 96 kbps LC3` live capture & `liblc3` decode (267/267 frames, 0 errors), RFCOMM Port 10 handshake (`0x1009`/`0x100D`), and E-Ink banner rendering are directly verified on live hardware.
  - Core Port 10 telemetry, haptic/LED cues, OGG wireless download, and E-Ink backup/upload/restore were hardware-verified upstream by `george-wyy` on TX firmware `2.0.2.4`.
  - Experimental meeting-mode switching and Codex quota stay **OFF** by default (`config.json`).

---

## Credits & License

MIT License — see [LICENSE](LICENSE) and [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md).

- Upstream app architecture & protocol implementations: **[george-wyy/mic-pro-mac](https://github.com/george-wyy/mic-pro-mac)** (MIT, Copyright © 2026 Mic Pro Mac contributors)
- Protocol research, RFCOMM Port 12 `48 kHz LC3` decoding, 18-setting CLI, E-Ink banner rendering & English localization: **[yigitkonur/reverse-engineering-insta360-mic](https://github.com/yigitkonur/reverse-engineering-insta360-mic)**
- Runtime LC3 decoder: **[google/liblc3](https://github.com/google/liblc3)** (Apache-2.0, loaded dynamically via Homebrew)

Unofficial, unaffiliated project. Insta360 and Mic Pro belong to their respective trademark owner.
