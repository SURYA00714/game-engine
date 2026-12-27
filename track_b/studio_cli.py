#!/usr/bin/env python3
"""Headless CLI backend for the native Godot 4.7.2 APGE AI Studio EditorPlugin.

Routes every prompt through `track_b/agent.py` (Plan -> Tools -> Validate -> Compile
-> Godot 4.7.2 Headless Verify -> Self-Debug Loop) and guarantees strict single-line
JSON on stdout.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

TRACK_B = Path(__file__).resolve().parent
sys.path.insert(0, str(TRACK_B))

import agent

MAX_PROMPT_CHARS = 1_000
ALLOWED_MODES = (
    "gdscript_agent",
    "auto",
    "full_scene",
    "create_entity",
    "define_behavior",
    "place_level_layout",
    "define_dialogue",
)


def main() -> int:
    parser = argparse.ArgumentParser(description="APGE Track B Agent CLI backend.")
    parser.add_argument("--mode", default="auto", choices=ALLOWED_MODES)
    parser.add_argument("--prompt", required=True)
    args = parser.parse_args()
    try:
        prompt = args.prompt.strip()
        if not prompt or len(prompt) > MAX_PROMPT_CHARS:
            raise ValueError(f"prompt must be 1..{MAX_PROMPT_CHARS} chars")
        res = agent.run_agent(prompt, mode=args.mode)
        print(json.dumps(res))
        return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
