#!/usr/bin/env python3
"""Track B Step 5: end-to-end live pipeline demo.

Flow:
  natural-language prompt -> Gemini (constrained JSON) -> validator
  -> deterministic compiler (.tscn) -> Godot 4.7.2 headless verify
"""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import check_godot
import compiler
import gemini_client as gc

TRACK_B = Path(__file__).resolve().parent
OUT_DIR = TRACK_B / "demo_output"
VERIFY_GD = TRACK_B / "godot_verify.gd"
LOG_PATH = OUT_DIR / "training_log.jsonl"


def main() -> int:
    prompt_beh = (
        "Create a cave guard FSM named goblin_guard that starts in idle, "
        "switches to patrol after 3 seconds, chases when player is within 9 meters, "
        "attacks within 2 meters, and dies when health reaches zero."
    )
    prompt_ent = (
        "Create an enemy entity named Goblin Guard with entity_id goblin_guard, "
        "capsule base mesh, 80 health, move speed 4.2, radius 0.5, "
        "lod1_standard, capsule collision, no shadow casting, max draw distance 40, "
        "referencing behavior goblin_guard."
    )
    prompt_lvl = (
        "Create a small 6x6 rock cave room named goblin_room with tile_size_m 2.0, "
        "a spawn tile at (1,1), rock_floor corridor across the center, rock_wall along "
        "the top edge, an exit at (4,4), and place entity_ref goblin_guard at (3,2)."
    )
    prompt_dlg = (
        "Create a short 2-line dialogue named scout_warning starting at warn_1 "
        "from Scout warning about the goblin guard, with one choice to continue to warn_2 "
        "and one choice ending the dialogue."
    )

    print("1/4 Generating validated schemas via Gemini API...")
    behavior = gc.generate_validated("define_behavior", prompt_beh)
    gc.log_validated_pair(LOG_PATH, "define_behavior", prompt_beh, behavior)
    print(f"    [ok] behavior_id={behavior['behavior_id']} states={len(behavior['states'])}")

    entity = gc.generate_validated("create_entity", prompt_ent)
    # Keep cross-file ref consistent with generated behavior if model picked a slightly different id.
    entity["behavior_ref"] = behavior["behavior_id"]
    gc.log_validated_pair(LOG_PATH, "create_entity", prompt_ent, entity)
    print(f"    [ok] entity_id={entity['entity_id']} mesh={entity['base_mesh']}")

    level = gc.generate_validated("place_level_layout", prompt_lvl)
    for plc in level["placements"]:
        plc["entity_ref"] = entity["entity_id"]
    gc.log_validated_pair(LOG_PATH, "place_level_layout", prompt_lvl, level)
    print(
        f"    [ok] level_id={level['level_id']} tiles={len(level['tiles'])} "
        f"placements={len(level['placements'])}"
    )

    dialogue = gc.generate_validated("define_dialogue", prompt_dlg)
    gc.log_validated_pair(LOG_PATH, "define_dialogue", prompt_dlg, dialogue)
    print(f"    [ok] dialogue_id={dialogue['dialogue_id']} lines={len(dialogue['lines'])}")

    print("2/4 Compiling deterministic Godot 4 .tscn...")
    manifest = compiler.compile_scene(
        [entity], [behavior], level, [dialogue], OUT_DIR, attach_runtime=True
    )
    scene_path = OUT_DIR / manifest["scene_file"]
    print(f"    [ok] scene={scene_path}")
    print(f"    [ok] sha256={manifest['scene_sha256']} nodes={manifest['node_count']}")

    print("3/4 Running Godot 4.7.2 headless verification...")
    godot = check_godot.find_godot4()
    if godot is None:
        print("error: Godot 4.x not found", file=sys.stderr)
        return 1
    proc = subprocess.run(
        [str(godot), "--headless", "--script", str(VERIFY_GD), "--", str(scene_path)],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
        shell=False,
    )
    print(proc.stdout.strip())
    if proc.returncode != 0:
        print(proc.stderr.strip(), file=sys.stderr)
        return 1

    print("4/4 DONE — Track B Step 5 end-to-end pipeline PASSED.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
