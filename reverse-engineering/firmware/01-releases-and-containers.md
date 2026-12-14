# official releases and nested containers

**evidence:** statically confirmed, derived

**scope:** offline inspection of official transmitter packages

**last checked:** 2026-12-14

four official transmitter releases were inspected offline without installing them:

| release | bytes | download MD5 | locally derived SHA-256 |
| --- | ---: | --- | --- |
| 1.0.0.0 | 2,042,104 | `680c8d00058ecb6ea49d09b856a2b2fe` | `d761ab73c01bc9c19923ada0a838f27f3c43667dbe2ee9d78a7ce022bceb5fda` |
| 1.1.0.7 | 2,048,492 | `832a1d02fc03bf36559458b944510483` | `1dc41ceedd6499f3809a97232c10abf313c4f7c2d9bab3bd205f0462926cbe8a` |
| 2.0.2.4 | 2,371,064 | `80b7d0988efdabffa5d40232fbb3bf26` | `86371f9d3afd8af4e006402602dbd93ad6377a9f6263a86826c80156e9c55972` |
| 2.2.0.4 | 2,924,056 | `5909306cfa0a055e80ce35ef2f16a4d3` | `0b5a05d6670b64e92ecc3f089934945ce414f51ef0b9f8d3cf9b11b9bf797c12` |

obtain packages from the official [Mic Pro download page](https://www.insta360.com/download/insta360-mic-pro). this repository does not redistribute them.

## container stack

**section evidence:** statically confirmed

```text
AOTA
├── ota.xml
└── TEMP.bin (ACTHHTCA)
    ├── boot/recovery payload
    └── 32 KiB XZ/LZMA blocks (concatenated; e.g. 118 in 2.0.2.4, 138 in 2.2.0.4)
        └── AOTA
            ├── ota.xml
            ├── app.bin (ACTHHTCA)
            ├── sdfs.bin
            └── sdfs_k.bin
```

outer and inner AOTA headers contain tables, offsets, sizes, flags, and CRC-32 values. ACTHHTCA headers describe a raw payload followed by bounded 32 KiB XZ streams that must be concatenated to reconstruct the inner AOTA container. SDFS uses a fixed directory with offsets, sizes, metadata words, and sum32 tags. all parsed ranges are bounded before use, and overlapping or traversal-style names fail closed.

## what changed

**section evidence:** derived

the 2.x releases keep the same container stack while substantially growing `sdfs.bin` (beamforming/NPU models) and `app.bin` (super-directional algorithm updates, wireless OGG recording export, and Tencent WorkBuddy integration). `smicspp.adt` configures the full NPU AI noise-reduction pipeline (`funcNr`, `SNRPP`, `AILEVEL`, `funcGEQ`) for RFCOMM port 12 LC3 audio, whereas `smiccall.adt` (classic HFP 16 kHz) includes only `funcGEQ` and `funcDgain`.
