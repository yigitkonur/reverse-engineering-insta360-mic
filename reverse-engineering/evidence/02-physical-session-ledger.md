# physical session ledger

**evidence:** physically confirmed

**scope:** privacy-filtered stock transmitter observations

**last checked:** 2026-07-19

this is the short ledger, minus real serials, raw identities, local timestamps, and private payloads.

| session | result | mutations |
| --- | --- | --- |
| classic Bluetooth serial probe | one bounded request timed out with zero response bytes | none |
| BLE scan before pairing mode | no stock advertisement match in the scan window | none |
| BLE wallpaper-info read | exact service and FIFO topology; one `0x1009` response with one transmitter record and one wallpaper ID | none |
| BLE settings read | sequential `0x1014` reads returned 6-byte Common and 12-byte More snapshots | none |
| early authorization attempts | authorization state requested a physical confirmation; sessions stopped before preflight | none |
| physical-confirmation capture | a single button press produced the inbound authorization notification; the first parser rejected its recovered 38-byte body | none |
| guarded vibration test | More byte 9 changed from `1` to `0`; acknowledgement and full readback matched | one normal-setting SET, zero retries, zero rollback |
| current-wallpaper read | wallpaper selection succeeded and a 17-byte manifest returned type 3, ID 0 | none |

the last wallpaper session did not reach an accepted file-data chunk. a complete physical wallpaper export and every wallpaper upload stage therefore remain unverified.

no session in this project flashed firmware, used OTA or DFU, formatted storage, erased recordings, granted authorization programmatically, or exposed a raw command sender.
