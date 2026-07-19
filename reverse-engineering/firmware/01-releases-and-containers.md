# official releases and nested containers

**evidence:** statically confirmed, derived

**scope:** offline inspection of official transmitter packages

**last checked:** 2026-07-19

two official transmitter releases were inspected without installing them:

| release | bytes | download MD5 | locally derived SHA-256 |
| --- | ---: | --- | --- |
| 1.0.0.0 | 2,042,104 | `680c8d00058ecb6ea49d09b856a2b2fe` | `d761ab73c01bc9c19923ada0a838f27f3c43667dbe2ee9d78a7ce022bceb5fda` |
| 1.1.0.7 | 2,048,492 | `832a1d02fc03bf36559458b944510483` | `1dc41ceedd6499f3809a97232c10abf313c4f7c2d9bab3bd205f0462926cbe8a` |

obtain packages from the official [Mic Pro download page](https://www.insta360.com/download/insta360-mic-pro). this repository does not redistribute them.

## container stack

**section evidence:** statically confirmed

```text
AOTA
├── ota.xml
└── TEMP.bin (ACTHHTCA)
    ├── boot/recovery payload
    └── XZ/LZMA blocks
        └── AOTA
            ├── ota.xml
            ├── app.bin (ACTHHTCA)
            ├── sdfs.bin
            └── sdfs_k.bin
```

outer and inner AOTA headers contain tables, offsets, sizes, flags, and CRC-32 values. ACTHHTCA headers describe a raw payload followed by bounded XZ streams. SDFS uses a fixed directory with offsets, sizes, metadata words, and sum32 tags. all parsed ranges are bounded before use, and overlapping or traversal-style names fail closed.

## what changed

**section evidence:** derived

the two releases keep the same high-level inventory. changes concentrate in the application and Bluetooth/beamforming resources rather than adding or removing SDFS entries. that makes cross-release comparison useful without pretending the packages are source code.
