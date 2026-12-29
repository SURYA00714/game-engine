#!/usr/bin/env python3
"""Unit tests for track_b/skills_loader.py and skill markdown packs."""

from __future__ import annotations

import unittest
from pathlib import Path

import skills_loader as sl

FLAPPY_PATH = Path(__file__).resolve().parent / "demo_output" / "generated" / "flappy_bird_2d.gd"


class TestSkillsAndLinter(unittest.TestCase):
    def test_load_skill_pack_selects_genre(self) -> None:
        pack_2d = sl.load_skill_pack(is_2d=True)
        self.assertIn("2D Arcade", pack_2d)
        self.assertIn("Mandatory QA", pack_2d)
        self.assertNotIn("3D Interactive", pack_2d)

        pack_3d = sl.load_skill_pack(is_2d=False)
        self.assertIn("3D Interactive", pack_3d)
        self.assertIn("Mandatory QA", pack_3d)
        self.assertNotIn("2D Arcade", pack_3d)

    def test_linter_catches_common_defects(self) -> None:
        bad = (
            "extends Node3D\n"
            "func _ready() -> void:\n"
            "    var x := 5\n"
            "\tvar arr: Array[Node] = Array()\n"
            "\tvar mi: MeshInstance3D = MeshInstance3D.new()\n"
            "\tmi.set_surface_override_material(2, StandardMaterial3D.new())\n"
        )
        errors, _ = sl.lint_gdscript_quality(bad, is_2d=False)
        joined = "\n".join(errors)
        self.assertIn(":=", joined)
        self.assertIn("= Array()", joined)
        self.assertIn("BoxMesh", joined)
        self.assertIn("TAB", joined)

    def test_flappy_bird_passes_linter_cleanly(self) -> None:
        code = FLAPPY_PATH.read_text(encoding="utf-8")
        errors, warnings = sl.lint_gdscript_quality(code, is_2d=True)
        self.assertEqual(errors, [], f"unexpected errors: {errors}")
        self.assertEqual(warnings, [], f"unexpected warnings: {warnings}")


if __name__ == "__main__":
    unittest.main()
