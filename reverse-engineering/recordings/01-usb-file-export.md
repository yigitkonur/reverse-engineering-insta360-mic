# USB recording-file export

**evidence:** physically confirmed, statically confirmed

**scope:** non-destructive host-side WAV copying

**last checked:** 2026-07-19

**section evidence:** the USB mass-storage behavior was observed physically; filename semantics, recording modes, and the documented copy workflow were confirmed from the stock software and official manual. the defensive export design is derived from those observations and has not been exercised against the transmitter by this public package.

the transmitter's observed USB interface is mass storage. Insta360 documents connecting the transmitter to a computer, opening the mounted volume, and copying `.wav` files:

- [internal recording with transmitter](https://onlinemanual.insta360.com/micpro/en-us/operation-tutorial/function/internal-recording)
- [export internal recording file](https://onlinemanual.insta360.com/micpro/en-us/camera/transmitter-internal-recording/export-recording-file)

original and processed recordings are distinguished in filenames, and the product supports 24-bit and 32-bit-float recording modes. the transmitter USB cable is not presented as a real-time USB microphone in this workflow.

a safe host export opens only regular non-symlink WAV files, validates bounded RIFF/RF64 headers, binds source identity/size/time/hash, copies to a private staging file on a different destination volume, verifies SHA-256, and publishes without replacement. it never writes to the source volume.

formatting storage is a separate destructive product operation. it is not part of file export and is intentionally absent from the public package.
