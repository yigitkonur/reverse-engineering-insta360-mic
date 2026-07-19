# filesystems, resources, and symbol evidence

**evidence:** statically confirmed, inferred

**scope:** paraphrased observations; no extracted vendor content

**last checked:** 2026-07-19

## platform evidence

**section evidence:** statically confirmed

validated headers, entry points, strings, and runtime markers identify an Actions Semiconductor ARM/Thumb platform using Zephyr components. release 1.1.0.7 exposes an application entry point at `0x10034619`; its boot/recovery image entry point is `0x13002ab1`.

## wallpaper paths

**section evidence:** statically confirmed

the application contains independently recovered names for E-Ink receive initialization, data receive, file read request/data, wallpaper information, wallpaper selection, manual refresh, display temperature, CRC validation, and refresh completion. these names line up with the app's normal file channel rather than its updater.

firmware control flow separates processed type-2 panel data from type-3 metadata. type-2 completion schedules the E-Ink worker; metadata finalizes separately. the processed region is bounded by `0x7000`, while metadata storage is bounded by `0x38000`.

## what we infer

**section evidence:** inferred

the normal product feature set does not require replacing firmware. the recovered app and firmware already contain wallpaper selection, acknowledged file transfer, display refresh, and attribute GET/SET handlers. changing firmware would add risk without solving the interoperability problem this research targets.
