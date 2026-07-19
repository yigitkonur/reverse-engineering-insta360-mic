# reverse-engineering the insta360 mic pro

short version: yep, the stock mic pro protocol exposes the E-Ink wallpaper and normal transmitter settings without replacing the firmware. this repository documents the evidence and ships a deliberately offline-only toolkit for inspecting captures, firmware containers, images, and setting snapshots.

this is an unofficial, unaffiliated interoperability-research project. it does not connect to a microphone, does not transmit BLE or USB commands, and does not flash firmware. Insta360 and Mic Pro are trademarks of their respective owner.

## what we actually proved

- **physically confirmed:** the transmitter exposes a custom BLE service with separate write and notification FIFOs; application frames and message correlation were decoded from live responses (EV-002, EV-003, EV-004).
- **physically confirmed:** TX Common is six bytes and TX More is twelve bytes, giving 18 decoded normal settings (EV-012, EV-013).
- **physically confirmed:** one—and only one—setting mutation was exercised: vibration changed from On to Off, followed by exact readback. there were no retries and no rollback (EV-014).
- **statically confirmed:** the E-Ink panel payload is a 240 × 208, six-color, packed 4-bpp image. a 240 × 240 PNG accompanies it, and the packed bitmap's MD5 is used as its identifier (EV-001, EV-005, EV-006, EV-007, EV-008).
- **physically confirmed:** current-wallpaper metadata and a 17-byte file manifest were read from the transmitter (EV-010).
- **not yet physically completed:** no full wallpaper data stream was reconstructed and no wallpaper upload was attempted (EV-011). the other 17 settings were not mutated (EV-015), Auto Clear remains unresolved (EV-016), and rollback after a wallpaper BEGIN must not be assumed (EV-018).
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
