#!/usr/bin/env python3
"""Unit tests for Track B v1 JSON schemas and deterministic validator."""

from __future__ import annotations

import copy
import json
import unittest
from pathlib import Path

import validator as tv

FIXTURES = Path(__file__).resolve().parent / "fixtures"


def load_fixture(filename: str) -> dict:
    with (FIXTURES / filename).open("r", encoding="utf-8") as fh:
        return json.load(fh)


class TestTrackBSchemas(unittest.TestCase):
    def test_all_valid_fixtures_pass(self) -> None:
        cases = [
            ("create_entity", "valid_entity.json"),
            ("define_behavior", "valid_behavior.json"),
            ("place_level_layout", "valid_level.json"),
            ("define_dialogue", "valid_dialogue.json"),
        ]
        for schema_name, fname in cases:
            doc = load_fixture(fname)
            tv.validate_document(schema_name, doc)

    def test_rejects_extra_injected_field(self) -> None:
        doc = load_fixture("valid_entity.json")
        doc["script_override"] = "OS.execute('rm -rf /')"
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("create_entity", doc)

    def test_rejects_bad_enum_and_nan(self) -> None:
        doc = load_fixture("valid_entity.json")
        doc["entity_type"] = "god_mode"
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("create_entity", doc)

        doc2 = load_fixture("valid_entity.json")
        doc2["stats"]["move_speed"] = float("nan")
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("create_entity", doc2)

    def test_rejects_dangling_fsm_and_dialogue_refs(self) -> None:
        beh = load_fixture("valid_behavior.json")
        beh["transitions"][0]["to_state"] = "nonexistent"
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("define_behavior", beh)

        dlg = load_fixture("valid_dialogue.json")
        dlg["lines"][0]["choices"][0]["next_line_id"] = "missing_line"
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("define_dialogue", dlg)

    def test_rejects_out_of_bounds_tile_and_duplicate_tile(self) -> None:
        lvl = load_fixture("valid_level.json")
        bad_oob = copy.deepcopy(lvl)
        bad_oob["placements"][0]["x"] = 8  # valid range is 0..7
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("place_level_layout", bad_oob)

        bad_dup = copy.deepcopy(lvl)
        bad_dup["tiles"].append({"x": 0, "y": 0, "tile_type": "rock_floor"})
        with self.assertRaises(tv.ValidationError):
            tv.validate_document("place_level_layout", bad_dup)


if __name__ == "__main__":
    unittest.main()
