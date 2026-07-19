from __future__ import annotations

import re
from pathlib import Path


ROOT = Path(__file__).parents[1]
NOTES = ROOT / "reverse-engineering"
README = ROOT / "README.md"
EVIDENCE = {
    "physically confirmed",
    "statically confirmed",
    "derived",
    "inferred",
    "unverified",
}
EXPECTED_NOTES = {
    "evidence/01-method-and-confidence.md",
    "evidence/02-physical-session-ledger.md",
    "evidence/03-confirmed-inferred-and-open.md",
    "safety/01-publication-boundary.md",
    "hardware/01-confirmed-host-interfaces.md",
    "firmware/01-releases-and-containers.md",
    "firmware/02-filesystems-resources-and-symbols.md",
    "transport/01-ble-gatt-and-discovery.md",
    "transport/02-authorization-and-physical-presence.md",
    "protocol/01-frame-envelope-and-segmentation.md",
    "protocol/02-command-and-file-channel-map.md",
    "transmitter/01-read-only-query-surface.md",
    "settings/01-transmitter-attribute-schema.md",
    "settings/02-guarded-whole-group-writes.md",
    "settings/03-unresolved-auto-clear-group.md",
    "wallpaper/01-eink-image-and-storage-format.md",
    "wallpaper/02-current-image-readback.md",
    "wallpaper/03-acknowledged-upload-state-machine.md",
    "wallpaper/04-backup-and-transaction-gates.md",
    "wallpaper/05-labels-refresh-and-ghosting.md",
    "receiver/01-usb-hid-transport.md",
    "receiver/02-settings-and-timecode.md",
    "recordings/01-usb-file-export.md",
    "sources/01-primary-sources.md",
    "sources/02-reproducibility.md",
}


def note_paths() -> list[Path]:
    return sorted(NOTES.glob("*/*.md"))


def test_exact_note_inventory() -> None:
    actual = {str(path.relative_to(NOTES)) for path in note_paths()}
    assert actual == EXPECTED_NOTES


def test_every_note_has_evidence_header() -> None:
    for path in note_paths():
        text = path.read_text(encoding="utf-8")
        header = next(
            (line.lower() for line in text.splitlines() if line.lower().startswith("**evidence:**")),
            "",
        )
        assert header, path
        assert any(label in header for label in EVIDENCE), path
        grades = [label for label in EVIDENCE if label in header]
        if len(grades) > 1:
            assert "**section evidence:**" in text.lower(), path


def test_notes_contain_no_private_or_placeholder_markers() -> None:
    forbidden = (
        "/" + "Users/",
        "Mac" + ".lan",
        "TODO",
        "TBD",
        "FIXME",
        "TX_SERIAL_EXAMPLE_REAL",
    )
    for path in note_paths():
        text = path.read_text(encoding="utf-8")
        assert not any(token in text for token in forbidden), path
        assert not re.search(r"\bBZ[A-Z0-9]{10,}\b", text), path


def test_public_claim_ledger_uses_stable_ids() -> None:
    ledger = (NOTES / "evidence/03-confirmed-inferred-and-open.md").read_text(
        encoding="utf-8"
    )
    claim_ids = re.findall(r"\bEV-\d{3}\b", ledger)
    assert len(claim_ids) >= 15
    assert len(claim_ids) == len(set(claim_ids))


def test_readme_links_every_note_exactly_once() -> None:
    readme = README.read_text(encoding="utf-8")
    for relative in sorted(EXPECTED_NOTES):
        target = f"reverse-engineering/{relative}"
        assert readme.count(f"]({target})") == 1, target


def test_readme_claim_ids_exist_in_ledger() -> None:
    readme = README.read_text(encoding="utf-8")
    ledger = (NOTES / "evidence/03-confirmed-inferred-and-open.md").read_text(
        encoding="utf-8"
    )
    readme_ids = set(re.findall(r"\bEV-\d{3}\b", readme))
    ledger_ids = set(re.findall(r"\bEV-\d{3}\b", ledger))
    assert len(readme_ids) >= 8
    assert readme_ids <= ledger_ids


def test_readme_states_the_public_safety_boundary() -> None:
    readme = README.read_text(encoding="utf-8").lower()
    required = (
        "unofficial",
        "offline-only",
        "does not connect",
        "does not flash",
        "no license",
        "vibration",
        "wallpaper upload",
    )
    for phrase in required:
        assert phrase in readme
