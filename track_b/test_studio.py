#!/usr/bin/env python3
"""Offline unit tests for track_b/studio_server.py validation."""

from __future__ import annotations

import unittest

import studio_server as ss


class TestStudioValidation(unittest.TestCase):
    def test_valid_request(self) -> None:
        mode, prompt = ss.validate_studio_request(
            {"mode": "full_scene", "prompt": "  Create a rock bridge cavern  "}
        )
        self.assertEqual(mode, "full_scene")
        self.assertEqual(prompt, "Create a rock bridge cavern")

    def test_rejects_bad_mode_and_prompts(self) -> None:
        bad_payloads = [
            "not an object",
            {"mode": "exec_shell", "prompt": "hello"},
            {"mode": "full_scene", "prompt": "   "},
            {"mode": "full_scene", "prompt": "a" * (ss.MAX_PROMPT_CHARS + 1)},
        ]
        for payload in bad_payloads:
            with self.assertRaises(ValueError):
                ss.validate_studio_request(payload)


if __name__ == "__main__":
    unittest.main()
