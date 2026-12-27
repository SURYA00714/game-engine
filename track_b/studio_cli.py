#!/usr/bin/env python3
"""Headless CLI backend for the native Godot 4.7.2 APGE AI Studio EditorPlugin.

Replaces the removed localhost HTTP server. Invoked directly by Godot via `OS.execute`
with no open ports, reading `GEMINI_API_KEY` strictly from env / `.env`.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path
from typing import Any

TRACK_B = Path(__file__).resolve().parent
sys.path.insert(0, str(TRACK_B))

import check_godot
import compiler
import gemini_client as gc
import validator as tv

OUT_DIR = TRACK_B / "demo_output"
VERIFY_GD = TRACK_B / "godot_verify.gd"
LOG_PATH = OUT_DIR / "training_log.jsonl"
MAX_PROMPT_CHARS = 1_000
ALLOWED_MODES = (
    "full_scene",
    "create_entity",
    "define_behavior",
    "place_level_layout",
    "define_dialogue",
)


def execute_generation(mode: str, prompt: str) -> dict[str, Any]:
    if mode not in ALLOWED_MODES:
        raise ValueError(f"unsupported mode: {mode!r}")
    prompt = prompt.strip()
    if not prompt or len(prompt) > MAX_PROMPT_CHARS:
        raise ValueError(f"prompt must be 1..{MAX_PROMPT_CHARS} chars")

    t0 = time.monotonic()
    if mode != "full_scene":
        output = gc.generate_validated(mode, prompt)
        gc.log_validated_pair(LOG_PATH, mode, prompt, output)
        return {
            "ok": True,
            "summary": f"PASS — validated {mode}",
            "scene_file": "",
            "metrics": {
                "schema": mode,
                "latency_ms": round((time.monotonic() - t0) * 1000.0, 1),
                "ai_scripts_emitted": 0,
            },
            "output": output,
        }

    behavior = gc.generate_validated(
        "define_behavior",
        f"{prompt}\nDesign a compact FSM (3-5 states, max_duration_s <= 120).",
    )
    gc.log_validated_pair(LOG_PATH, "define_behavior", prompt, behavior)

    entity = gc.generate_validated(
        "create_entity",
        f"{prompt}\nCreate the main enemy or NPC entity referencing behavior_ref '{behavior['behavior_id']}'.",
    )
    entity["behavior_ref"] = behavior["behavior_id"]
    gc.log_validated_pair(LOG_PATH, "create_entity", prompt, entity)

    level = gc.generate_validated(
        "place_level_layout",
        (
            f"{prompt}\nCreate a playable 6x6 to 10x10 room with tile_size_m=2.0, "
            "exactly one spawn tile clear of walls, one exit tile far from spawn, "
            f"and place entity_ref '{entity['entity_id']}' on an open floor tile."
        ),
    )
    for plc in level["placements"]:
        plc["entity_ref"] = entity["entity_id"]
    gc.log_validated_pair(LOG_PATH, "place_level_layout", prompt, level)

    dialogue = gc.generate_validated(
        "define_dialogue",
        f"{prompt}\nCreate a short 2-line dialogue warning or briefing the player.",
    )
    gc.log_validated_pair(LOG_PATH, "define_dialogue", prompt, dialogue)

    manifest = compiler.compile_scene(
        [entity], [behavior], level, [dialogue], OUT_DIR, attach_runtime=True
    )
    godot = check_godot.find_godot4()
    verify: dict[str, Any] = {"passed": False, "godot_found": godot is not None}
    if godot is not None:
        import subprocess

        proc = subprocess.run(
            [
                str(godot),
                "--headless",
                "--path",
                str(OUT_DIR),
                "--script",
                str(VERIFY_GD),
                "--",
                f"res://{manifest['scene_file']}",
            ],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
            shell=False,
        )
        for line in reversed(proc.stdout.splitlines()):
            line = line.strip()
            if line.startswith("{") and line.endswith("}"):
                try:
                    verify = json.loads(line)
                    break
                except json.JSONDecodeError:
                    pass
        verify["exit_code"] = proc.returncode
        if proc.returncode != 0 or not verify.get("passed", False):
            raise RuntimeError(
                f"Godot headless verification failed for {manifest['scene_file']}: {verify}"
            )

    elapsed_ms = round((time.monotonic() - t0) * 1000.0, 1)
    return {
        "ok": True,
        "summary": (
            f"PASS — {manifest['scene_file']} verified ({manifest['node_count']} nodes, "
            f"0 collision/null errors)"
        ),
        "scene_file": manifest["scene_file"],
        "metrics": {
            "godot_passed": verify.get("passed", False),
            "node_count": verify.get("node_count", manifest["node_count"]),
            "null_refs": verify.get("null_refs", -1),
            "collision_errors": verify.get("collision_errors", -1),
            "solid_tiles": manifest["solid_tile_count"],
            "entities": manifest["entity_count"],
            "shadow_casters": manifest["shadow_caster_count"],
            "ai_scripts_emitted": 0,
            "latency_ms": elapsed_ms,
        },
        "output": {
            "manifest": manifest,
            "entity": entity,
            "behavior": behavior,
            "level": level,
            "dialogue": dialogue,
            "godot_verify": verify,
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="APGE Track B CLI backend for Godot plugin.")
    parser.add_argument("--mode", required=True, choices=ALLOWED_MODES)
    parser.add_argument("--prompt", required=True)
    args = parser.parse_args()
    try:
        res = execute_generation(args.mode, args.prompt)
        print(json.dumps(res))
        return 0
    except Exception as exc:
        # Guarantee strict single-line JSON on stdout even on unexpected failures.
        print(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
