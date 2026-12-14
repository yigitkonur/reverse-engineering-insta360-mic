# confirmed hardware and host interfaces

**evidence:** physically confirmed, statically confirmed

**scope:** transmitter, receiver, and host-visible surfaces

**last checked:** 2026-12-14

## display and radio

**section evidence:** physically confirmed

Insta360's [hardware specifications](https://onlinemanual.insta360.com/micpro/en-us/specs/hardware) list a 1.22-inch, 240 x 208, 197 PPI, six-color E-Ink transmitter display and Bluetooth 5.4. those dimensions match the recovered processed bitmap exactly: 240 x 208 x 4 bits equals 24,960 bytes. public hardware teardown evidence identifies the Actions Semiconductor ATS3231AL AI audio SoC (NPU+DSP), AKM AK5704 ADC, three MEMS microphones, and 32 GB eMMC on the transmitter, paired with a Nuvoton NAU88L21YG codec in the receiver.

the product also uses a separate 2.4 GHz microphone link between transmitter and receiver. that link is not the BLE or RFCOMM control channel documented here.

## transmitter USB

**section evidence:** physically confirmed

the tested transmitter enumerated as USB VID `0x10D6`, PID `0xB00D`, with one mass-storage interface. the mounted volume exposed recording files. it did not present a control, HID, vendor, or real-time USB-audio interface in that capture.

## BLE and classic Bluetooth

**section evidence:** physically confirmed

both BLE GATT and classic Bluetooth RFCOMM work on a paired transmitter:

- BLE GATT exposes the custom app-control service (`e49a25f8-...`) and standard Battery Service (`0x180F`).
- Classic Bluetooth exposes standard HFP (`16 kHz` mono CoreAudio input/output via `smiccall.adt`, without NPU AI noise reduction) plus three vendor RFCOMM channels discovered live via macOS SDP:
  - **RFCOMM 10** (`0000e003-0000-1000-8000-00805f9b34fb`): speaks the same `FE EF` app-control protocol (`0x1009`, `0x100D`, `0x1014`, `0x1015`, `0x1005`, wallpaper, and OGG recording export) without needing BLE pairing mode.
  - **RFCOMM 11** (`6a2252e5-b077-438f-8080-ac9825eaaa88`): carries the `AA 10` Tencent / WorkBuddy control protocol (CRC-16/CCITT-FALSE).
  - **RFCOMM 12** (standard SPP `0x1101`): carries `FE EF FD` / `FC EF FD` Insta360 Direct Connect traffic, including `0xF3` control/telemetry and `0xF1` live **48 kHz / 96 kbps LC3** audio routed through the full NPU AI noise-reduction pipeline (`smicspp.adt`).

note on macOS `IOBluetooth`: callers must allow `IOBluetoothCoreBluetoothCoordinator` to reach the powered-on state (~0.5 s of run-loop execution) before opening RFCOMM channels; opening on tick 0 fails silently with an API-misuse error in `bluetoothd`.

## receiver

**section evidence:** statically confirmed

the receiver has a touchscreen and USB-C/adapter workflow documented by Insta360. APK recovery indicates a USB HID report path for desktop-style control, but its exact live macOS descriptor and report exchange have not yet been physically captured.
