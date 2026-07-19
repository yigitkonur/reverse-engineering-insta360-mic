from __future__ import annotations

import ast
from pathlib import Path


ROOT = Path(__file__).parents[1]
SRC = ROOT / "src" / "insta360_mic_re"
FORBIDDEN_IMPORTS = {
    "CoreBluetooth",
    "bleak",
    "bluetooth",
    "hid",
    "socket",
    "subprocess",
    "usb",
}
FORBIDDEN_COMMANDS = {"apply", "authorize", "connect", "flash", "send", "write"}


def test_public_modules_have_no_device_or_network_imports() -> None:
    imported: set[str] = set()
    for path in SRC.glob("*.py"):
        tree = ast.parse(path.read_text(encoding="utf-8"))
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                imported.update(alias.name.split(".", 1)[0] for alias in node.names)
            elif isinstance(node, ast.ImportFrom) and node.module:
                imported.add(node.module.split(".", 1)[0])
    assert imported.isdisjoint(FORBIDDEN_IMPORTS)


def test_cli_exposes_only_offline_verbs() -> None:
    from insta360_mic_re.cli import build_parser

    help_text = build_parser().format_help().lower()
    assert FORBIDDEN_COMMANDS.isdisjoint(help_text.split())
