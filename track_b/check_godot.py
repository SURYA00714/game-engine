#!/usr/bin/env python3
"""Detects, version-checks, and runs headless verification on Godot 4.x."""

from __future__ import annotations

import json
import shutil
import subprocess
import tempfile
from pathlib import Path

import compiler

TRACK_B = Path(__file__).resolve().parent
FIXTURES = TRACK_B / "fixtures"
VERIFY_GD = TRACK_B / "godot_verify.gd"


def find_godot4() -> Path | None:
    """Finds a Godot 4.x executable on PATH or in `~/.local/bin`."""
    candidates: list[Path] = []
    for name in ("godot4", "godot"):
        found = shutil.which(name)
        if found:
            candidates.append(Path(found))
    local_bin = Path.home() / ".local" / "bin"
    for name in ("godot4", "godot"):
        p = local_bin / name
        if p.is_file():
            candidates.append(p)
    repo_godot = TRACK_B.parent / "godot"
    if repo_godot.is_dir():
        for p in sorted(repo_godot.glob("Godot_v4*"), reverse=True):
            if p.is_file():
                candidates.append(p)

    for path in candidates:
        try:
            proc = subprocess.run(
                [str(path), "--version"],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
                shell=False,
            )
            if proc.returncode == 0 and proc.stdout.strip().startswith("4."):
                return path
        except (OSError, subprocess.TimeoutExpired):
            continue
    return None


def verify_fixture_scene() -> int:
    godot = find_godot4()
    if godot is None:
        print(
            json.dumps(
                {
                    "godot_found": False,
                    "message": "Godot 4.x not found on PATH or ~/.local/bin/godot4",
                }
            )
        )
        return 1

    ver = subprocess.run(
        [str(godot), "--version"],
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
        shell=False,
    ).stdout.strip()

    ent = json.loads((FIXTURES / "valid_entity.json").read_text(encoding="utf-8"))
    beh = json.loads((FIXTURES / "valid_behavior.json").read_text(encoding="utf-8"))
    lvl = json.loads((FIXTURES / "valid_level.json").read_text(encoding="utf-8"))
    dlg = json.loads((FIXTURES / "valid_dialogue.json").read_text(encoding="utf-8"))

    with tempfile.TemporaryDirectory() as tmp:
        manifest = compiler.compile_scene([ent], [beh], lvl, [dlg], Path(tmp))
        scene_path = Path(tmp) / manifest["scene_file"]
        proc = subprocess.run(
            [str(godot), "--headless", "--script", str(VERIFY_GD), "--", str(scene_path)],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
            shell=False,
        )
        report = {
            "godot_found": True,
            "godot_path": str(godot),
            "godot_version": ver,
            "exit_code": proc.returncode,
            "scene_sha256": manifest["scene_sha256"],
            "verifier_stdout": proc.stdout.strip(),
            "verifier_stderr": proc.stderr.strip(),
        }
        print(json.dumps(report, indent=2))
        return 0 if proc.returncode == 0 else 1


if __name__ == "__main__":
    raise SystemExit(verify_fixture_scene())
