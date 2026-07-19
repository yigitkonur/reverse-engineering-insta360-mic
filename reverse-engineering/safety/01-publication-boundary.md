# publication and safety boundary

**evidence:** derived

**scope:** what this public repository intentionally cannot do

**last checked:** 2026-07-19

short version: this is an interoperability notebook with offline tools, not a firmware flasher or a device control client.

## included

- independently authored protocol and format descriptions;
- decode-only frame and readback validation;
- bounded inspection of user-supplied official firmware packages;
- local E-Ink conversion and a non-executable transfer manifest;
- an 18-field settings snapshot decoder and byte-diff planner;
- synthetic tests that contain no private device identity.

## excluded

- Bluetooth, USB HID, or receiver transports;
- connection, pairing, authorization, notification, or command transmitters;
- whole-group SET builders and file-upload frame builders;
- firmware packing, signing, patching, OTA, DFU, SWD, or JTAG instructions;
- certificate-pinning or physical-presence bypasses;
- storage formatting, recording deletion, factory reset, or deep-clear execution;
- firmware, APKs, extracted resources, vendor artwork, fonts, factory wallpapers, or decompiled source;
- real serials, BLE identifiers, canonical identity bytes, logs, screenshots, and local filesystem paths.

the tool may explain where a destructive boundary exists. it does not turn that explanation into a one-command recipe. no warranty is made, and the project is unofficial and unaffiliated with Insta360.
