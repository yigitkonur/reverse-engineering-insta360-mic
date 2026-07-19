from __future__ import annotations

import json

import pytest

from insta360_mic_re.cli import main
from insta360_mic_re.settings import (
    FIELDS,
    Group,
    SettingsError,
    decode_snapshot,
    plan_change,
)


def test_schema_contains_exactly_18_physically_read_settings() -> None:
    assert len(FIELDS[Group.TX_COMMON]) == 6
    assert len(FIELDS[Group.TX_MORE]) == 12
    assert [field.offset for field in FIELDS[Group.TX_COMMON].values()] == list(range(6))
    assert [field.offset for field in FIELDS[Group.TX_MORE].values()] == list(range(12))


@pytest.mark.parametrize(
    "group,raw,field,value,offset",
    [
        (Group.TX_COMMON, bytes(6), "gain_db", -6, 2),
        (Group.TX_COMMON, bytes(6), "noise_reduction", "strong", 3),
        (Group.TX_MORE, bytes(12), "vibration", "on", 9),
        (Group.TX_MORE, bytes(12), "auto_power_off", "on", 11),
    ],
)
def test_plan_changes_one_expected_byte(group, raw, field, value, offset) -> None:
    plan = plan_change(group, raw, field, value)
    assert plan.changed_offsets == (offset,)
    assert plan.before == raw
    assert sum(a != b for a, b in zip(plan.before, plan.after, strict=True)) == 1
    assert plan.device_contacted is False
    assert plan.executable is False


def test_decodes_signed_gain_and_enums() -> None:
    decoded = decode_snapshot(Group.TX_COMMON, bytes([0, 1, 0xFA, 2, 1, 1]))
    assert decoded == {
        "recording": "off",
        "mute": "on",
        "gain_db": -6,
        "noise_reduction": "strong",
        "pure_vocals": "on",
        "tone": "full",
    }


@pytest.mark.parametrize("gain", (-13, 13, "loud"))
def test_rejects_invalid_gain(gain: object) -> None:
    with pytest.raises(SettingsError, match="-12 through 12"):
        plan_change(Group.TX_COMMON, bytes(6), "gain_db", gain)


def test_rejects_wrong_snapshot_length_and_unknown_enum() -> None:
    with pytest.raises(SettingsError, match="exactly 12"):
        decode_snapshot(Group.TX_MORE, bytes(11))
    with pytest.raises(SettingsError, match="unknown raw value"):
        decode_snapshot(Group.TX_MORE, bytes([0, 0, 0, 0, 0, 0, 9, 0, 0, 0, 0, 0]))


def test_auto_clear_groups_are_not_part_of_public_schema() -> None:
    assert {int(group) for group in Group} == {0x1000, 0x1012}


def test_plan_setting_cli_is_non_executable(capsys: pytest.CaptureFixture[str]) -> None:
    assert main(
        ["plan-setting", "tx_more", bytes(12).hex(), "vibration", "on"]
    ) == 0
    report = json.loads(capsys.readouterr().out)
    assert report["changed_offsets"] == [9]
    assert report["device_contacted"] is False
    assert report["executable"] is False
    serialized = json.dumps(report).lower()
    assert "command" not in serialized
    assert "message_id" not in serialized
    assert "serial" not in serialized
