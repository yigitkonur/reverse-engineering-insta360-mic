# BLE GATT and discovery

**evidence:** physically confirmed, statically confirmed

**scope:** stock transmitter app-control transport

**last checked:** 2026-07-19

## exact topology

**section evidence:** physically confirmed

| purpose | UUID |
| --- | --- |
| service | `e49a25f8-f69a-11e8-8eb2-f2801f1b9fd1` |
| notify FIFO | `e49a28e1-f69a-11e8-8eb2-f2801f1b9fd1` |
| write FIFO | `e49a25e0-f69a-11e8-8eb2-f2801f1b9fd1` |
| client configuration descriptor | `00002902-0000-1000-8000-00805f9b34fb` |

a physical pairing-mode session exposed the exact service, a write/write-without-response FIFO, and a notify-only FIFO. notification subscription completed before the first query. CoreBluetooth reported a 244-byte write-without-response allowance on that connection, but the recovered application profile itself caps payloads at 221 bytes plus a 9-byte frame header.

## discovery is not the display name

**section evidence:** statically confirmed

the visible Bluetooth name can change. the stock Android scanner can identify a transmitter through version-2 manufacturer data: the low company-identifier byte is `2`, and `vendor[0] & 0x1f` selects product key `2`. advertising the exact service is another strong signal. service and FIFO topology remain the final authority after connection.

Insta360's [app connection guide](https://onlinemanual.insta360.com/micpro/en-us/operation-tutorial/connection-pairing/app) documents triple-pressing the transmitter power button to enter pairing mode and a separate first-connection confirmation.

## byte-stream behavior

**section evidence:** physically confirmed

notifications are arbitrary byte chunks, not guaranteed frame boundaries. a correct client needs stream resynchronization and length-based extraction before protocol decoding. the public package implements only that offline decoder; it contains no BLE import or connection path.
