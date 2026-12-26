#!/usr/bin/env python3
"""Offline unit tests for track_b/gemini_client.py (no live API key required)."""

from __future__ import annotations

import json
import os
import unittest
from pathlib import Path
from unittest import mock

import gemini_client as gc
import validator as tv

FIXTURES = Path(__file__).resolve().parent / "fixtures"


class TestGeminiClient(unittest.TestCase):
    def test_build_request_body_sets_json_schema_mode(self) -> None:
        body = gc.build_request_body("create_entity", "A small rock goblin sentry")
        gen_cfg = body["generationConfig"]
        self.assertEqual(gen_cfg["responseMimeType"], "application/json")
        self.assertIn("responseSchema", gen_cfg)
        self.assertEqual(gen_cfg["responseSchema"]["type"], "OBJECT")
        self.assertIn("optimization", gen_cfg["responseSchema"]["properties"])

    def test_missing_api_key_fails_cleanly(self) -> None:
        with mock.patch.object(gc, "_load_env_key", return_value=""):
            with self.assertRaises(RuntimeError):
                gc.generate_validated("create_entity", "test")

    def test_extract_and_validate_accepts_valid_and_rejects_bad(self) -> None:
        valid_ent = json.loads((FIXTURES / "valid_entity.json").read_text(encoding="utf-8"))
        envelope = {
            "candidates": [
                {"content": {"parts": [{"text": json.dumps(valid_ent)}]}}
            ]
        }
        out = gc.extract_and_validate("create_entity", envelope)
        self.assertEqual(out["entity_id"], "cave_sentry")

        bad_ent = dict(valid_ent, script_override="evil()")
        bad_env = {
            "candidates": [
                {"content": {"parts": [{"text": json.dumps(bad_ent)}]}}
            ]
        }
        with self.assertRaises(tv.ValidationError):
            gc.extract_and_validate("create_entity", bad_env)


if __name__ == "__main__":
    unittest.main()
