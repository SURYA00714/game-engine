#!/usr/bin/env python3
"""Track B Autonomous Tool-Using Game Builder Agent.

Follows the Dec 25 master guide:
  Goal -> Plan -> Bounded Tools (create_entity / define_behavior / place_level_layout /
  define_dialogue) -> Validate -> Compile (.tscn) -> Godot 4.7.2 Headless Verify
  -> Self-Debug Retry Loop -> Return structured trace + scene file.

Every single output is ALWAYS compiled to a viewable, headless-verified `.tscn`
so single-entity prompts like "create a circle" immediately display in Godot 4.7.2.
"""

from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path
from typing import Any

import check_godot
import compiler
import gemini_client as gc
import validator as tv

TRACK_B = Path(__file__).resolve().parent
OUT_DIR = TRACK_B / "demo_output"
VERIFY_GD = TRACK_B / "godot_verify.gd"
LOG_PATH = OUT_DIR / "training_log.jsonl"


def _tool_verify_scene(scene_file: str) -> dict[str, Any]:
    godot = check_godot.find_godot4()
    if godot is None:
        return {"passed": False, "godot_found": False, "error": "Godot 4.x not found"}
    proc = subprocess.run(
        [
            str(godot),
            "--headless",
            "--path",
            str(OUT_DIR),
            "--script",
            str(VERIFY_GD),
            "--",
            f"res://{scene_file}",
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
                parsed = json.loads(line)
                parsed["exit_code"] = proc.returncode
                return parsed
            except json.JSONDecodeError:
                pass
    return {
        "passed": proc.returncode == 0,
        "exit_code": proc.returncode,
        "stderr": proc.stderr.strip()[:240],
    }


def _build_showcase_level(entity_id: str) -> dict[str, Any]:
    """Minimal deterministic 4x4 lit showcase stage for single-entity requests (e.g. 'circle')."""
    tiles = []
    for y in range(4):
        for x in range(4):
            ttype = "spawn" if (x, y) == (1, 3) else "rock_floor"
            tiles.append({"x": x, "y": y, "tile_type": ttype})
    return {
        "schema_version": 1,
        "level_id": f"{entity_id[:22]}_view",
        "grid_width": 4,
        "grid_height": 4,
        "tile_size_m": 2.0,
        "tiles": tiles,
        "placements": [{"entity_ref": entity_id, "x": 2, "y": 1, "yaw_deg": 0}],
    }


def _build_placeholder_behavior(behavior_id: str) -> dict[str, Any]:
    return {
        "schema_version": 1,
        "behavior_id": behavior_id,
        "initial_state": "idle",
        "states": [{"state_id": "idle", "action": "idle", "max_duration_s": 10.0}],
        "transitions": [],
    }


def _build_placeholder_dialogue(entity_name: str) -> dict[str, Any]:
    return {
        "schema_version": 1,
        "dialogue_id": "showcase_info",
        "entry_line_id": "info",
        "lines": [
            {
                "line_id": "info",
                "speaker": "Inspector",
                "text": f"Previewing AI-generated object: {entity_name}.",
                "choices": [],
            }
        ],
    }


def _decide_plan(prompt: str, mode: str) -> list[str]:
    """Determines the exact ordered tool plan for this prompt."""
    if mode in ("create_entity", "define_behavior", "place_level_layout", "define_dialogue"):
        return [mode]
    low = prompt.lower()
    room_words = ("room", "level", "cave", "dungeon", "arena", "map", "maze", "bridge", "corridor")
    beh_words = ("guard", "enemy", "goblin", "patrol", "chase", "attack", "fsm", "ai", "boss")
    dlg_words = ("dialogue", "talk", "npc", "merchant", "scout", "say", "warn", "story")
    if any(w in low for w in room_words) or (
        any(w in low for w in beh_words) and any(w in low for w in dlg_words)
    ):
        return ["define_behavior", "create_entity", "place_level_layout", "define_dialogue"]
    if any(w in low for w in beh_words):
        return ["define_behavior", "create_entity"]
    return ["create_entity"]


def run_agent(prompt: str, mode: str = "auto", max_debug_rounds: int = 2) -> dict[str, Any]:
    """Executes the full Plan -> Tool Calls -> Compile -> Verify -> Self-Debug loop."""
    t0 = time.monotonic()
    plan = _decide_plan(prompt, mode)
    trace: list[dict[str, Any]] = [{"step": "plan", "tools": plan}]

    entity: dict[str, Any] | None = None
    behavior: dict[str, Any] | None = None
    level: dict[str, Any] | None = None
    dialogue: dict[str, Any] | None = None

    # 1. Execute planned AI tools with built-in validator retry feedback.
    if "define_behavior" in plan:
        behavior = gc.generate_validated(
            "define_behavior",
            f"{prompt}\nDesign a compact FSM (3-5 states, max_duration_s <= 120).",
        )
        gc.log_validated_pair(LOG_PATH, "define_behavior", prompt, behavior)
        trace.append({"step": "tool:define_behavior", "id": behavior["behavior_id"]})

    if "create_entity" in plan:
        bref_hint = (
            f" Set behavior_ref to '{behavior['behavior_id']}'."
            if behavior is not None
            else " Set behavior_ref to null."
        )
        entity = gc.generate_validated(
            "create_entity",
            f"{prompt}\nPick the closest base_mesh enum.{bref_hint}",
        )
        entity["behavior_ref"] = behavior["behavior_id"] if behavior is not None else None
        gc.log_validated_pair(LOG_PATH, "create_entity", prompt, entity)
        trace.append(
            {"step": "tool:create_entity", "id": entity["entity_id"], "mesh": entity["base_mesh"]}
        )

    if "place_level_layout" in plan:
        eid_hint = f"entity_ref '{entity['entity_id']}'" if entity else "entity_ref 'prop_01'"
        level = gc.generate_validated(
            "place_level_layout",
            (
                f"{prompt}\nCreate a playable 6x6 to 10x10 room with tile_size_m=2.0, "
                "one spawn tile clear of walls, one exit tile far from spawn, "
                f"and place {eid_hint} on an open floor tile."
            ),
        )
        if entity is not None:
            for plc in level["placements"]:
                plc["entity_ref"] = entity["entity_id"]
        gc.log_validated_pair(LOG_PATH, "place_level_layout", prompt, level)
        trace.append({"step": "tool:place_level_layout", "id": level["level_id"]})

    if "define_dialogue" in plan:
        dialogue = gc.generate_validated(
            "define_dialogue",
            f"{prompt}\nCreate a short 2-line dialogue for this scene.",
        )
        gc.log_validated_pair(LOG_PATH, "define_dialogue", prompt, dialogue)
        trace.append({"step": "tool:define_dialogue", "id": dialogue["dialogue_id"]})

    # 2. Ensure every request ALWAYS produces a viewable, verifiable 3D Godot scene.
    if entity is None:
        entity = {
            "schema_version": 1,
            "entity_id": "showcase_prop",
            "entity_type": "prop",
            "name": "Showcase Prop",
            "base_mesh": "rock_pillar",
            "stats": {"max_health": 1, "move_speed": 0.0, "radius": 0.5},
            "optimization": {
                "lod_tier": "lod1_standard",
                "collision_mode": "box",
                "shadow_caster": False,
                "max_draw_distance_m": 40.0,
            },
            "behavior_ref": behavior["behavior_id"] if behavior else None,
        }
    if behavior is None:
        behavior = _build_placeholder_behavior("showcase_idle")
        if entity["behavior_ref"] is not None:
            entity["behavior_ref"] = behavior["behavior_id"]
    if level is None:
        level = _build_showcase_level(entity["entity_id"])
    if dialogue is None:
        dialogue = _build_placeholder_dialogue(entity["name"])

    # 3. Compile -> Verify -> Self-Debug loop.
    manifest: dict[str, Any] = {}
    verify: dict[str, Any] = {}
    for attempt in range(max_debug_rounds + 1):
        try:
            manifest = compiler.compile_scene(
                [entity], [behavior], level, [dialogue], OUT_DIR, attach_runtime=True
            )
            trace.append(
                {"step": "tool:compile_scene", "attempt": attempt, "scene": manifest["scene_file"]}
            )
        except tv.ValidationError as exc:
            trace.append({"step": "debug:compile_error", "attempt": attempt, "error": str(exc)})
            if attempt >= max_debug_rounds:
                raise
            # Self-repair showcase layout fallback on invalid placement/grid.
            level = _build_showcase_level(entity["entity_id"])
            continue

        verify = _tool_verify_scene(manifest["scene_file"])
        trace.append({"step": "tool:verify_scene", "attempt": attempt, "passed": verify.get("passed")})
        if verify.get("passed", False):
            break
        if attempt >= max_debug_rounds:
            raise RuntimeError(f"Godot verify failed after {attempt + 1} attempts: {verify}")
        # Self-repair: fall back to clean showcase stage and retry verify.
        level = _build_showcase_level(entity["entity_id"])

    elapsed_ms = round((time.monotonic() - t0) * 1000.0, 1)
    return {
        "ok": True,
        "summary": (
            f"AGENT PASS — {manifest['scene_file']} verified "
            f"({verify.get('node_count', manifest['node_count'])} nodes, 0 errors)"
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
        "trace": trace,
        "output": {
            "manifest": manifest,
            "entity": entity,
            "behavior": behavior,
            "level": level,
            "dialogue": dialogue,
            "godot_verify": verify,
        },
    }
