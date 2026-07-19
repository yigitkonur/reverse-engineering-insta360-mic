from __future__ import annotations

import struct
from dataclasses import dataclass
from enum import IntEnum


class SettingsError(ValueError):
    """Raised when a captured settings snapshot or proposed diff is invalid."""


class Group(IntEnum):
    TX_COMMON = 0x1000
    TX_MORE = 0x1012

    @property
    def size(self) -> int:
        return 6 if self is Group.TX_COMMON else 12


@dataclass(frozen=True)
class Field:
    offset: int
    choices: tuple[str, ...] | None


@dataclass(frozen=True)
class ChangePlan:
    group: Group
    field: str
    before: bytes
    after: bytes
    before_value: str | int
    after_value: str | int
    changed_offsets: tuple[int, ...]
    device_contacted: bool = False
    executable: bool = False


BOOLEAN = ("off", "on")
FIELDS: dict[Group, dict[str, Field]] = {
    Group.TX_COMMON: {
        "recording": Field(0, BOOLEAN),
        "mute": Field(1, BOOLEAN),
        "gain_db": Field(2, None),
        "noise_reduction": Field(3, ("off", "weak", "strong")),
        "pure_vocals": Field(4, BOOLEAN),
        "tone": Field(5, ("normal", "full", "bright")),
    },
    Group.TX_MORE: {
        "bit_32_float": Field(0, BOOLEAN),
        "internal_record_stereo": Field(1, BOOLEAN),
        "loop_recording": Field(2, BOOLEAN),
        "record_file_type": Field(3, ("original", "original_and_processed")),
        "low_cut": Field(4, BOOLEAN),
        "auto_gain": Field(5, ("off", "auto", "dynamic")),
        "sound_direction": Field(
            6,
            ("omnidirectional", "front", "front_and_back", "super_pointing"),
        ),
        "power_button": Field(
            7,
            ("record_then_noise_reduction", "noise_reduction_then_record"),
        ),
        "disable_buttons": Field(8, BOOLEAN),
        "vibration": Field(9, BOOLEAN),
        "led": Field(10, BOOLEAN),
        "auto_power_off": Field(11, BOOLEAN),
    },
}


def _semantic(field_name: str, field: Field, raw: int) -> str | int:
    if field.choices is None:
        value = struct.unpack("<b", bytes([raw]))[0]
        if not -12 <= value <= 12:
            raise SettingsError(f"{field_name} has unknown raw value {value}")
        return value
    if raw >= len(field.choices):
        raise SettingsError(f"{field_name} has unknown raw value {raw}")
    return field.choices[raw]


def decode_snapshot(group: Group, raw: bytes) -> dict[str, str | int]:
    if not isinstance(group, Group):
        raise SettingsError("group must be TX_COMMON or TX_MORE")
    if not isinstance(raw, bytes):
        raise SettingsError("snapshot must be immutable bytes")
    if len(raw) != group.size:
        raise SettingsError(
            f"{group.name} snapshot must contain exactly {group.size} bytes"
        )
    return {
        name: _semantic(name, field, raw[field.offset])
        for name, field in FIELDS[group].items()
    }


def _normalize(value: object) -> str:
    return str(value).strip().lower().replace("-", "_").replace(" ", "_")


def _encode(field_name: str, field: Field, value: object) -> tuple[int, str | int]:
    if field.choices is None:
        try:
            gain = int(str(value), 10)
        except ValueError as exc:
            raise SettingsError("gain_db must be an integer from -12 through 12") from exc
        if not -12 <= gain <= 12:
            raise SettingsError("gain_db must be an integer from -12 through 12")
        return gain & 0xFF, gain
    normalized = _normalize(value)
    try:
        return field.choices.index(normalized), normalized
    except ValueError as exc:
        raise SettingsError(
            f"{field_name} must be one of: {', '.join(field.choices)}"
        ) from exc


def plan_change(
    group: Group, raw: bytes, field_name: str, value: object
) -> ChangePlan:
    before_values = decode_snapshot(group, raw)
    normalized_field = _normalize(field_name)
    try:
        field = FIELDS[group][normalized_field]
    except KeyError as exc:
        raise SettingsError(
            f"unsupported {group.name} field: {field_name!r}"
        ) from exc
    encoded, _ = _encode(normalized_field, field, value)
    if raw[field.offset] == encoded:
        raise SettingsError("proposed value already matches the captured snapshot")
    proposed = bytearray(raw)
    proposed[field.offset] = encoded
    after = bytes(proposed)
    after_values = decode_snapshot(group, after)
    changed = tuple(
        offset
        for offset, (before_byte, after_byte) in enumerate(
            zip(raw, after, strict=True)
        )
        if before_byte != after_byte
    )
    if changed != (field.offset,):
        raise SettingsError("plan must change exactly one expected byte")
    return ChangePlan(
        group,
        normalized_field,
        raw,
        after,
        before_values[normalized_field],
        after_values[normalized_field],
        changed,
    )
