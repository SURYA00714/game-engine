#!/usr/bin/env python3
"""Deterministic, pure-stdlib validator for Track B JSON schemas (v1).

Enforces both JSON-Schema structural constraints (types, bounds, enums,
patterns, additionalProperties=false) and cross-field referential invariants
(FSM states, dialogue links, level grid bounds) before any data reaches Godot.
"""

from __future__ import annotations

import json
import math
import re
from pathlib import Path
from typing import Any

SCHEMA_DIR = Path(__file__).resolve().parent / "schemas"


class ValidationError(ValueError):
    """Raised when a document violates its schema or cross-field invariants."""


def _load_schema(name: str) -> dict[str, Any]:
    path = SCHEMA_DIR / f"{name}.schema.json"
    if not path.is_file():
        raise ValidationError(f"unknown schema: {name!r}")
    with path.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def _check_type(value: Any, expected: str | list[str], path: str) -> None:
    allowed = [expected] if isinstance(expected, str) else expected
    matched = False
    for kind in allowed:
        if kind == "null" and value is None:
            matched = True
        elif kind == "boolean" and isinstance(value, bool):
            matched = True
        elif kind == "integer" and isinstance(value, int) and not isinstance(value, bool):
            matched = True
        elif kind == "number" and isinstance(value, (int, float)) and not isinstance(value, bool):
            if not math.isfinite(value):
                raise ValidationError(f"{path}: non-finite number {value!r}")
            matched = True
        elif kind == "string" and isinstance(value, str):
            matched = True
        elif kind == "array" and isinstance(value, list):
            matched = True
        elif kind == "object" and isinstance(value, dict):
            matched = True
    if not matched:
        raise ValidationError(f"{path}: expected type {allowed}, got {type(value).__name__}")


def validate_node(value: Any, schema: dict[str, Any], path: str = "$") -> None:
    if "const" in schema and value != schema["const"]:
        raise ValidationError(f"{path}: expected const {schema['const']!r}, got {value!r}")
    if "type" in schema:
        _check_type(value, schema["type"], path)
    if value is None:
        return

    if "enum" in schema and value not in schema["enum"]:
        raise ValidationError(f"{path}: value {value!r} not in enum {schema['enum']}")

    if isinstance(value, str):
        if "minLength" in schema and len(value) < schema["minLength"]:
            raise ValidationError(f"{path}: string shorter than {schema['minLength']}")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            raise ValidationError(f"{path}: string longer than {schema['maxLength']}")
        if "pattern" in schema and re.fullmatch(schema["pattern"], value) is None:
            raise ValidationError(f"{path}: string {value!r} fails pattern {schema['pattern']!r}")
        if any(ord(ch) < 32 and ch not in ("\n", "\t") for ch in value):
            raise ValidationError(f"{path}: string contains disallowed control character")

    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if not math.isfinite(value):
            raise ValidationError(f"{path}: non-finite number {value!r}")
        if "minimum" in schema and value < schema["minimum"]:
            raise ValidationError(f"{path}: {value} < minimum {schema['minimum']}")
        if "maximum" in schema and value > schema["maximum"]:
            raise ValidationError(f"{path}: {value} > maximum {schema['maximum']}")

    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            raise ValidationError(f"{path}: array length < {schema['minItems']}")
        if "maxItems" in schema and len(value) > schema["maxItems"]:
            raise ValidationError(f"{path}: array length > {schema['maxItems']}")
        item_schema = schema.get("items")
        if isinstance(item_schema, dict):
            for idx, item in enumerate(value):
                validate_node(item, item_schema, f"{path}[{idx}]")

    if isinstance(value, dict):
        props = schema.get("properties", {})
        for req in schema.get("required", []):
            if req not in value:
                raise ValidationError(f"{path}: missing required field {req!r}")
        if schema.get("additionalProperties") is False:
            extra = set(value.keys()) - set(props.keys())
            if extra:
                raise ValidationError(f"{path}: unexpected field(s): {sorted(extra)}")
        for key, val in value.items():
            if key in props:
                validate_node(val, props[key], f"{path}.{key}")


def _check_cross_field(name: str, data: dict[str, Any]) -> None:
    if name == "define_behavior":
        state_ids = [s["state_id"] for s in data["states"]]
        if len(state_ids) != len(set(state_ids)):
            raise ValidationError("duplicate state_id in behavior")
        state_set = set(state_ids)
        if data["initial_state"] not in state_set:
            raise ValidationError(f"initial_state {data['initial_state']!r} not in states")
        for idx, tr in enumerate(data["transitions"]):
            if tr["from_state"] not in state_set:
                raise ValidationError(f"transitions[{idx}].from_state unknown: {tr['from_state']!r}")
            if tr["to_state"] not in state_set:
                raise ValidationError(f"transitions[{idx}].to_state unknown: {tr['to_state']!r}")

    elif name == "define_dialogue":
        line_ids = [ln["line_id"] for ln in data["lines"]]
        if len(line_ids) != len(set(line_ids)):
            raise ValidationError("duplicate line_id in dialogue")
        line_set = set(line_ids)
        if data["entry_line_id"] not in line_set:
            raise ValidationError(f"entry_line_id {data['entry_line_id']!r} not in lines")
        for li, ln in enumerate(data["lines"]):
            for ci, ch in enumerate(ln["choices"]):
                nxt = ch["next_line_id"]
                if nxt is not None and nxt not in line_set:
                    raise ValidationError(
                        f"lines[{li}].choices[{ci}].next_line_id unknown: {nxt!r}"
                    )

    elif name == "place_level_layout":
        w = data["grid_width"]
        h = data["grid_height"]
        seen_tiles: set[tuple[int, int]] = set()
        for idx, tile in enumerate(data["tiles"]):
            tx, ty = tile["x"], tile["y"]
            if tx >= w or ty >= h:
                raise ValidationError(f"tiles[{idx}] ({tx},{ty}) outside grid {w}x{h}")
            if (tx, ty) in seen_tiles:
                raise ValidationError(f"duplicate tile coordinate ({tx},{ty})")
            seen_tiles.add((tx, ty))
        for idx, plc in enumerate(data["placements"]):
            px, py = plc["x"], plc["y"]
            if px >= w or py >= h:
                raise ValidationError(f"placements[{idx}] ({px},{py}) outside grid {w}x{h}")


def validate_document(schema_name: str, data: Any) -> dict[str, Any]:
    schema = _load_schema(schema_name)
    validate_node(data, schema)
    if not isinstance(data, dict):
        raise ValidationError("root document must be an object")
    _check_cross_field(schema_name, data)
    return data
