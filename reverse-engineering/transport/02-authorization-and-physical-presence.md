# authorization and physical presence

**evidence:** physically confirmed, statically confirmed

**scope:** observed stock flow, not a bypass recipe

**last checked:** 2026-07-19

## two different gestures

**section evidence:** physically confirmed

triple-pressing before discovery places the transmitter in app pairing mode. that is distinct from the single power-button press requested after connection for first-time authorization. treating those as one gesture caused early guarded attempts to disconnect before the required notification could arrive.

## protocol states

**section evidence:** statically confirmed

the stock authorization query uses `0x100D`. state `1` means physical confirmation is still required; state `0` means the authorization is already accepted for the target. the physical press produces inbound-only command `0x100E`, not a normal message-ID/status response.

firmware construction establishes a 38-byte `0x100E` payload: two zero bytes, a 16-byte device type, a 16-byte serial field, one authorization byte, and three trailing zero bytes. the Android client appears to decode shifted offsets for this notification. the guarded parser instead uses the firmware layout and requires the exact previously observed identity.

## safety rule

**section evidence:** derived

physical presence cannot be replaced by a software grant. a guarded client may observe state, wait for the stock notification, and bind later work to the same exact identity. this public repository publishes no authorization request builder, listener, or transmitter.
