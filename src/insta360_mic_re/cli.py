from __future__ import annotations

import argparse
import json
from collections.abc import Sequence
from pathlib import Path


COMMANDS = (
    ("inspect-firmware", "inspect a local firmware container"),
    ("decode-frame", "decode captured FE EF bytes"),
    ("decode-spp", "decode captured FC EF FD SPP audio or control bytes"),
    ("prepare-wallpaper", "prepare local E-Ink files"),
    ("plan-setting", "compare a captured setting snapshot offline"),
)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="insta360-mic-re")
    subparsers = parser.add_subparsers(dest="command", required=True)
    for name, description in COMMANDS:
        command = subparsers.add_parser(name, help=description)
        if name == "inspect-firmware":
            command.add_argument("path", help="local firmware container")
            command.set_defaults(handler=_inspect_firmware)
        elif name == "decode-frame":
            command.add_argument("hex", help="captured frame bytes as hexadecimal")
            command.add_argument(
                "--show-payload",
                action="store_true",
                help="include privacy-sensitive payload bytes",
            )
            command.set_defaults(handler=_decode_frame)
        elif name == "decode-spp":
            command.add_argument("hex", help="captured FC EF FD packet bytes as hexadecimal")
            command.add_argument(
                "--show-payload",
                action="store_true",
                help="include raw payload or audio bytes",
            )
            command.set_defaults(handler=_decode_spp)
        elif name == "prepare-wallpaper":
            command.add_argument("source", help="local source image")
            command.add_argument("panel", help="new packed panel output")
            command.add_argument("metadata", help="new 240x240 PNG output")
            command.add_argument("--fit", choices=("contain", "cover"), default="contain")
            command.add_argument(
                "--dither",
                choices=("floyd-steinberg", "none"),
                default="floyd-steinberg",
            )
            command.add_argument(
                "--background",
                choices=("black", "white", "yellow", "red", "blue", "green"),
                default="white",
            )
            command.add_argument("--saturation", type=float, default=1.0)
            command.add_argument("--label", default=None, help="optional banner label text")
            command.add_argument(
                "--label-position", choices=("bottom", "top"), default="bottom"
            )
            command.add_argument(
                "--label-color",
                choices=("black", "white", "yellow", "red", "blue", "green"),
                default="white",
            )
            command.add_argument(
                "--label-bg",
                choices=("black", "white", "yellow", "red", "blue", "green"),
                default="black",
            )
            command.set_defaults(handler=_prepare_wallpaper)
        elif name == "plan-setting":
            command.add_argument("group", choices=("tx_common", "tx_more"))
            command.add_argument("snapshot", help="captured group bytes as hexadecimal")
            command.add_argument("field", help="setting field name")
            command.add_argument("value", help="proposed semantic value")
            command.set_defaults(handler=_plan_setting)
    return parser


def _inspect_firmware(args: argparse.Namespace) -> int:
    from .firmware import inspect_path

    print(json.dumps(inspect_path(Path(args.path)), indent=2, sort_keys=True))
    return 0


def _decode_frame(args: argparse.Namespace) -> int:
    from .frames import decode_frame

    frame = decode_frame(bytes.fromhex(args.hex))
    report: dict[str, object] = {
        "command": f"0x{frame.command:04x}",
        "sequence": frame.sequence,
        "segment": frame.segment.name,
        "payload_bytes": len(frame.payload),
    }
    if args.show_payload:
        report["payload_hex"] = frame.payload.hex(" ")
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


def _decode_spp(args: argparse.Namespace) -> int:
    from .frames import (
        decode_spp_packet,
        parse_lc3_audio_packet,
        parse_spp_control,
    )

    packet = decode_spp_packet(bytes.fromhex(args.hex))
    report: dict[str, object] = {
        "command": f"0x{packet.command:02x}",
        "flags": f"0x{packet.flags:04x}",
        "payload_bytes": len(packet.payload),
    }
    if packet.command == 0xF1:
        audio = parse_lc3_audio_packet(packet)
        report["lc3_audio"] = {
            "sequence": audio.sequence,
            "checksum": f"0x{audio.checksum:04x}",
            "frame_count": len(audio.frames),
            "frame_sizes": [len(frame.data) for frame in audio.frames],
            "timestamps": [frame.timestamp for frame in audio.frames],
        }
    elif packet.command == 0xF3:
        ctrl = parse_spp_control(packet)
        report["spp_control"] = {
            "subcommand": f"0x{ctrl.subcommand:02x}",
            "field_type": ctrl.field_type,
            "value": ctrl.value,
        }
    if args.show_payload:
        report["payload_hex"] = packet.payload.hex(" ")
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


def _prepare_wallpaper(args: argparse.Namespace) -> int:
    from .wallpaper import prepare_wallpaper

    result = prepare_wallpaper(
        Path(args.source),
        Path(args.panel),
        Path(args.metadata),
        fit=args.fit,
        dither=args.dither,
        background=args.background,
        saturation=args.saturation,
        label=args.label,
        label_position=args.label_position,
        label_color=args.label_color,
        label_bg=args.label_bg,
    )
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


def _plan_setting(args: argparse.Namespace) -> int:
    from .settings import Group, plan_change

    group = Group[args.group.upper()]
    plan = plan_change(group, bytes.fromhex(args.snapshot), args.field, args.value)
    print(
        json.dumps(
            {
                "group": group.name,
                "field": plan.field,
                "before_hex": plan.before.hex(" "),
                "after_hex": plan.after.hex(" "),
                "before_value": plan.before_value,
                "after_value": plan.after_value,
                "changed_offsets": list(plan.changed_offsets),
                "device_contacted": plan.device_contacted,
                "executable": plan.executable,
            },
            indent=2,
            sort_keys=True,
        )
    )
    return 0


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    handler = getattr(args, "handler", None)
    return handler(args) if handler else 0
