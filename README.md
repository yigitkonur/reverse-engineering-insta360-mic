# reverse-engineering the insta360 mic pro

short version: yep, the stock mic pro protocol exposes the E-Ink wallpaper, normal transmitter settings, and even a direct **48 kHz / 96 kbps LC3** Bluetooth audio stream (over RFCOMM port 12, bypassing macOS's 16 kHz HFP cap and enabling the transmitter's NPU AI noise reduction) without replacing the firmware.

this repository contains two clearly separated layers:

1. **research notebook + offline-only Python toolkit (`src/insta360_mic_re`)**: strictly offline inspection for captures, multi-chunk official firmware containers, E-Ink images, and setting diffs. the Python package does not connect to a microphone, does not transmit BLE or USB commands, and does not flash firmware.
2. **integrated native macOS companion (`macos-client/`, MIT-licensed)**: integrates [george-wyy/mic-pro-mac](https://github.com/george-wyy/mic-pro-mac) (menu bar, edge dock, control panel, RFCOMM port 10 control, guarded E-Ink backup/upload/restore, wireless OGG & USB recording export) together with our **48 kHz LC3 Bluetooth audio recorder/monitor** (RFCOMM port 12 + `liblc3`), full 18-setting guarded CLI, one-command Port 10 physical authorization, and E-Ink text banner rendering. no personal device serials or Bluetooth addresses are stored in git (runtime config lives in `~/Library/Application Support/MicProMac/config.json` with mode `0600`).

this is an unofficial, unaffiliated interoperability-research project. Insta360 and Mic Pro are trademarks of their respective owner.

## what we actually proved

- **physically confirmed:** the transmitter exposes a custom BLE service with separate write and notification FIFOs; application frames and message correlation were decoded from live responses (EV-002, EV-003, EV-004).
- **physically confirmed:** paired transmitters also expose classic Bluetooth RFCOMM port 10 (`FE EF` control without BLE pairing mode), port 11 (`AA 10` Tencent/WorkBuddy), and port 12 (`FC EF FD` Insta360 Direct Connect) (EV-023, EV-025).
- **physically confirmed:** RFCOMM port 12 (`FC EF FD F1`) streams **48 kHz / 96 kbps standard LC3** audio (3 × 10 ms 120-byte frames per 402-byte packet, CRC-16/X-25 protected) through the transmitter's AI noise-reduction pipeline (`smicspp.adt`); 89 live packets (267/267 frames) decoded cleanly with `liblc3` at 48 kHz with zero errors (EV-024).
- **physically confirmed:** TX Common is six bytes and TX More is twelve bytes, giving 18 decoded normal settings (EV-012, EV-013).
- **physically confirmed:** one—and only one—setting mutation was exercised: vibration changed from On to Off, followed by exact readback. there were no retries and no rollback (EV-014).
- **statically confirmed:** the E-Ink panel payload is a 240 × 208, six-color, packed 4-bpp image. a 240 × 240 PNG accompanies it, and the packed bitmap's MD5 is used as its identifier (EV-001, EV-005, EV-006, EV-007, EV-008).
- **physically confirmed:** current-wallpaper metadata and a 17-byte file manifest were read from the transmitter (EV-010).
- **statically confirmed:** official firmware releases up to `2.2.0.4` split the inner `AOTA` container across 32 KiB XZ chunks inside `TEMP.bin`, and firmware 2.x adds `0x1005` battery/power, `0x1017` recording attributes, `0x1020` meeting mode, and wireless OGG recording export (EV-020, EV-026).
- **not yet physically completed on this unit:** no full wallpaper data stream was reconstructed and no wallpaper upload was attempted on this unit yet (EV-011; independently verified on FW 2.0.2.4 by `george-wyy/mic-pro-mac`). the other 17 settings were not mutated (EV-015), Auto Clear remains unresolved (EV-016), and rollback after a wallpaper BEGIN must not be assumed (EV-018).
- **derived:** firmware replacement is not required for wallpapers or ordinary settings because the stock protocol already contains those operations (EV-021). this project still excludes every firmware-writing path.

the stable claim ledger is the source of truth for the labels above. “statically confirmed” means recovered from vendor software or firmware; it does not mean a live write succeeded.

## use the offline tools

python 3.11 or newer is required. run these commands from a clone:

```sh
python -m venv .venv
.venv/bin/python -m pip install -e '.[test]'
.venv/bin/python -m pytest -q
```

inspect a local firmware container without extracting or modifying it:

```sh
.venv/bin/insta360-mic-re inspect-firmware ./firmware.bin
```

decode one already-captured frame (payload bytes stay hidden unless explicitly requested):

```sh
.venv/bin/insta360-mic-re decode-frame 'fe ef 01 00 10 00 00 00 00'
```

prepare local panel and metadata files from an image; this creates files only and has no upload command:

```sh
.venv/bin/insta360-mic-re prepare-wallpaper ./source.png ./panel.bin ./metadata.png
```

compare a captured six-byte TX Common snapshot with one proposed field change; this emits a non-executable byte diff:

```sh
.venv/bin/insta360-mic-re plan-setting tx_common '00 00 00 00 00 00' vibration off
```

decode a captured RFCOMM port 12 `FC EF FD` SPP packet (`0xF1` 48 kHz LC3 audio or `0xF3` telemetry):

```sh
.venv/bin/insta360-mic-re decode-spp 'fc ef fd f3 ff 00 06 00 13 04 2e 00 00 00'
```

## use the native macOS client (`macos-client/`)

see `macos-client/README.md` and `macos-client/ACKNOWLEDGEMENTS.md` (MIT-licensed, integrating `george-wyy/mic-pro-mac` + 48 kHz LC3 audio + guarded 18-setting CLI + E-Ink text banners):

```sh
brew install liblc3
cd macos-client
python3 scripts/test-public.py
python3 scripts/setup-local-signing.py
./build.sh
open 'build/Mic Pro Probe.app'

# Configure your own paired Mic Pro (saved to ~/Library/Application Support/MicProMac/config.json, chmod 0600)
python3 scripts/configure-device.py --list
python3 scripts/configure-device.py --address AA:BB:CC:DD:EE:01 --suffix TEST01

# Live CLI examples
./micpro status
./micpro lc3-record --seconds 5 --out /tmp/mic-48khz.wav
./micpro lc3-monitor --subaction start
./micpro authorize --timeout 90
./micpro settings-get
./micpro settings-set --group tx_common --field gain_db --value 0
./micpro wallpaper-backup
./micpro wallpaper-render --image ./photo.png --out /tmp/eink.png --label "MIC PRO" --saturation 1.3
```

## safety boundary

the package has no BLE library, USB/HID library, socket client, subprocess launcher, frame encoder, raw sender, authorization grant, SET executor, firmware installer, OTA path, DFU path, erase command, or wallpaper uploader. generated wallpaper files and setting plans are inert host-side artifacts.

the research notes describe dangerous edges so implementers do not discover them by accident. in particular, a wallpaper BEGIN may erase type-specific storage before the transfer is complete. treat every future live-write experiment as a separate, explicitly authorized transaction with a fresh readback, backup, identity binding, bounded retries, and a tested recovery story.

## research notebook

### evidence and safety

- [method and confidence](reverse-engineering/evidence/01-method-and-confidence.md)
- [physical session ledger](reverse-engineering/evidence/02-physical-session-ledger.md)
- [confirmed, inferred, and still open](reverse-engineering/evidence/03-confirmed-inferred-and-open.md)
- [publication boundary](reverse-engineering/safety/01-publication-boundary.md)

### hardware and firmware

- [confirmed host interfaces](reverse-engineering/hardware/01-confirmed-host-interfaces.md)
- [releases and containers](reverse-engineering/firmware/01-releases-and-containers.md)
- [filesystems, resources, and symbols](reverse-engineering/firmware/02-filesystems-resources-and-symbols.md)

### transport and protocol

- [BLE GATT and discovery](reverse-engineering/transport/01-ble-gatt-and-discovery.md)
- [authorization and physical presence](reverse-engineering/transport/02-authorization-and-physical-presence.md)
- [frame envelope and segmentation](reverse-engineering/protocol/01-frame-envelope-and-segmentation.md)
- [command and file-channel map](reverse-engineering/protocol/02-command-and-file-channel-map.md)
- [transmitter read-only query surface](reverse-engineering/transmitter/01-read-only-query-surface.md)

### settings and wallpaper

- [transmitter attribute schema](reverse-engineering/settings/01-transmitter-attribute-schema.md)
- [guarded whole-group writes](reverse-engineering/settings/02-guarded-whole-group-writes.md)
- [unresolved Auto Clear group](reverse-engineering/settings/03-unresolved-auto-clear-group.md)
- [E-Ink image and storage format](reverse-engineering/wallpaper/01-eink-image-and-storage-format.md)
- [current-image readback](reverse-engineering/wallpaper/02-current-image-readback.md)
- [acknowledged upload state machine](reverse-engineering/wallpaper/03-acknowledged-upload-state-machine.md)
- [backup and transaction gates](reverse-engineering/wallpaper/04-backup-and-transaction-gates.md)
- [labels, refresh, and ghosting](reverse-engineering/wallpaper/05-labels-refresh-and-ghosting.md)

### receiver, recordings, and sources

- [receiver USB HID transport](reverse-engineering/receiver/01-usb-hid-transport.md)
- [receiver settings and timecode](reverse-engineering/receiver/02-settings-and-timecode.md)
- [USB recording-file export](reverse-engineering/recordings/01-usb-file-export.md)
- [primary sources](reverse-engineering/sources/01-primary-sources.md)
- [reproducibility](reverse-engineering/sources/02-reproducibility.md)

## legal note

the repository is provided for research and interoperability, with no warranty. there is intentionally no license file and no license grant: public visibility alone does not grant permission to copy, modify, or redistribute the code or text. use the vendor's supported tools when you need a supported workflow, and accept responsibility for any independent hardware experiment.
