#!/usr/bin/env python3
"""Tests for Track B Step 2 deterministic compiler and Step 3 verification."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import compiler
import validator as tv

FIXTURES = Path(__file__).resolve().parent / "fixtures"
VERIFY_GD = Path(__file__).resolve().parent / "godot_verify.gd"


def load_fixture(name: str) -> dict:
    with (FIXTURES / name).open("r", encoding="utf-8") as fh:
        return json.load(fh)


class TestTrackBCompiler(unittest.TestCase):
    def test_compile_is_deterministic_and_safe(self) -> None:
        ent = load_fixture("valid_entity.json")
        beh = load_fixture("valid_behavior.json")
        lvl = load_fixture("valid_level.json")
        dlg = load_fixture("valid_dialogue.json")

        with tempfile.TemporaryDirectory() as tmp1, tempfile.TemporaryDirectory() as tmp2:
            m1 = compiler.compile_scene([ent], [beh], lvl, [dlg], Path(tmp1))
            m2 = compiler.compile_scene([ent], [beh], lvl, [dlg], Path(tmp2))
            self.assertEqual(m1["scene_sha256"], m2["scene_sha256"])
            self.assertEqual(m1["script_refs_emitted"], 0)
            self.assertEqual(m1["shadow_caster_count"], 0)
            self.assertEqual(m1["solid_tile_count"], 5)
            self.assertEqual(m1["entity_count"], 1)

            tscn = (Path(tmp1) / m1["scene_file"]).read_text(encoding="utf-8")
            self.assertTrue(tscn.startswith("[gd_scene load_steps="))
            self.assertIn("format=3", tscn)
            self.assertNotIn("ExtResource", tscn)
            self.assertNotIn("script =", tscn)

            # Verify every SubResource reference resolves to a declared sub_resource id.
            declared = set(re.findall(r'\[sub_resource type="[^"]+" id="([^"]+)"\]', tscn))
            used = set(re.findall(r'SubResource\("([^"]+)"\)', tscn))
            self.assertTrue(used.issubset(declared), f"dangling subresources: {used - declared}")

            # Optional live Godot 4 headless verification if installed on PATH.
            godot_bin = shutil.which("godot4") or shutil.which("godot")
            if godot_bin is not None:
                proc = subprocess.run(
                    [godot_bin, "--headless", "--script", str(VERIFY_GD), "--", str(Path(tmp1) / m1["scene_file"])],
                    capture_output=True,
                    text=True,
                    timeout=20,
                    check=False,
                    shell=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_rejects_dangling_entity_and_behavior_refs(self) -> None:
        ent = load_fixture("valid_entity.json")
        beh = load_fixture("valid_behavior.json")
        lvl = load_fixture("valid_level.json")
        dlg = load_fixture("valid_dialogue.json")

        with tempfile.TemporaryDirectory() as tmp:
            # Missing behavior referenced by entity.
            with self.assertRaises(tv.ValidationError):
                compiler.compile_scene([ent], [], lvl, [dlg], Path(tmp))
            # Missing entity referenced by level placement.
            with self.assertRaises(tv.ValidationError):
                compiler.compile_scene([], [beh], lvl, [dlg], Path(tmp))


if __name__ == "__main__":
    unittest.main()
