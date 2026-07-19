# confirmed hardware and host interfaces

**evidence:** physically confirmed, statically confirmed

**scope:** transmitter, receiver, and host-visible surfaces

**last checked:** 2026-07-19

## display and radio

**section evidence:** physically confirmed

Insta360's [hardware specifications](https://onlinemanual.insta360.com/micpro/en-us/specs/hardware) list a 1.22-inch, 240 x 208, 197 PPI, six-color E-Ink transmitter display and Bluetooth 5.4. those dimensions match the recovered processed bitmap exactly: 240 x 208 x 4 bits equals 24,960 bytes.

the product also uses a separate 2.4 GHz microphone link between transmitter and receiver. that link is not the BLE app-control channel documented here.

## transmitter USB

**section evidence:** physically confirmed

the tested transmitter enumerated as USB VID `0x10D6`, PID `0xB00D`, with one mass-storage interface. the mounted volume exposed recording files. it did not present a control, HID, vendor, or real-time USB-audio interface in that capture.

## BLE and classic Bluetooth

**section evidence:** physically confirmed

the active stock app-control path is BLE GATT. a bounded classic Bluetooth serial hypothesis produced zero response bytes and was retired. OTA-related serial strings exist in firmware, but that surface is outside this project.

## receiver

**section evidence:** statically confirmed

the receiver has a touchscreen and USB-C/adapter workflow documented by Insta360. APK recovery indicates a USB HID report path for desktop-style control, but its exact live macOS descriptor and report exchange have not yet been physically captured.
