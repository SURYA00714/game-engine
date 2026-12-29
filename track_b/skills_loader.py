#!/usr/bin/env python3
"""Genre-aware skill loader and pre-sandbox GDScript quality linter for Track B."""

from __future__ import annotations

import re
from pathlib import Path

SKILLS_DIR = Path(__file__).resolve().parent / "skills"


def load_skill_pack(is_2d: bool) -> str:
    """Loads compact, relevant Godot 4.7 skill markdown files for the prompt."""
    names: list[str] = [
        "game_design_director.md",
        "godot_2d_arcade.md" if is_2d else "godot_3d_interactive.md",
        "godot_qa_checklist.md",
    ]
    blocks: list[str] = []
    for name in names:
        path = SKILLS_DIR / name
        if path.is_file():
            blocks.append(path.read_text(encoding="utf-8").strip())
    return "\n\n".join(blocks)


def lint_gdscript_quality(code: str, is_2d: bool) -> tuple[list[str], list[str]]:
    """Fast pre-sandbox static linter enforcing `godot-gdscript-patterns` & quality rules.

    Returns `(errors, warnings)`:
    - `errors` trigger immediate self-debug feedback before spending a Docker run.
    - `warnings` are non-fatal quality advisories logged in the agent trace.
    """
    errors: list[str] = []
    warnings: list[str] = []
    lines = code.splitlines()

    for lineno, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        # Strip inline string literals roughly so `":="` inside docs/text doesn't false-positive.
        no_str = re.sub(r'"[^"]*"', '""', line)
        if ":=" in no_str:
            errors.append(f"line {lineno}: avoid ':=' type inference; declare explicit type")
        if re.search(r"=\s*Array\(\)", no_str):
            errors.append(f"line {lineno}: use typed array literal `= []` instead of `= Array()`")
        if re.search(r"set_surface_override_material\(\s*[1-9]", no_str):
            errors.append(
                f"line {lineno}: BoxMesh has only surface 0; use child meshes for multi-colored faces"
            )
        if re.match(r"^( )+\S", line):
            errors.append(f"line {lineno}: use TAB indentation only (leading spaces found)")

    if is_2d and "CanvasLayer" not in code:
        warnings.append("2D game lacks CanvasLayer for HUD/overlays (may draw behind sprites/obstacles)")
    if not is_2d and "Camera3D.new()" in code and ".current = true" not in code:
        errors.append("3D script creates Camera3D.new() without setting `camera.current = true`")
    if is_2d and "KEY_R" not in code and "_reset" not in code:
        warnings.append("2D game appears to lack an instant restart handler (KEY_R / _reset)")
    if ("InputEventKey" in code or "is_key_pressed" in code) and "physical_keycode" not in code:
        warnings.append("use physical_keycode for layout-independent keyboard controls")

    return errors, warnings
