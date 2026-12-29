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
import sandbox
import skills_loader
import validator as tv

TRACK_B = Path(__file__).resolve().parent
OUT_DIR = TRACK_B / "demo_output"
VERIFY_GD = TRACK_B / "godot_verify.gd"
SCREENSHOT_GD = TRACK_B / "capture_screenshot.gd"
LOG_PATH = OUT_DIR / "training_log.jsonl"


def _tool_capture_screenshot(scene_file: str) -> dict[str, Any]:
    """Captures one real GPU-rendered PNG screenshot of `scene_file` via Godot 4.7.2."""
    godot = check_godot.find_godot4()
    if godot is None:
        return {"screenshot_saved": False, "error": "Godot 4.x not found"}
    out_png = OUT_DIR / f"{Path(scene_file).stem}.png"
    try:
        proc = subprocess.run(
            [
                str(godot),
                "--path",
                str(OUT_DIR),
                "--rendering-driver",
                "vulkan",
                "--script",
                str(SCREENSHOT_GD),
                "--",
                f"res://{scene_file}",
                str(out_png),
            ],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
            shell=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {"screenshot_saved": False, "error": str(exc)}
    for line in reversed(proc.stdout.splitlines()):
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                return json.loads(line)
            except json.JSONDecodeError:
                pass
    return {"screenshot_saved": False, "exit_code": proc.returncode}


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


def _is_2d_prompt(prompt: str) -> bool:
    low = prompt.lower()
    if "3d" in low:
        return False
    two_d_words = (
        "2d",
        "flappy",
        "snake",
        "pong",
        "tetris",
        "breakout",
        "asteroids",
        "platformer",
        "space invader",
        "side-scroll",
        "side scroll",
    )
    return any(w in low for w in two_d_words)


def _decide_plan(prompt: str, mode: str) -> list[str]:
    """Determines the exact ordered tool plan for this prompt."""
    if mode == "gdscript_agent":
        return ["gdscript_agent"]
    if mode in ("create_entity", "define_behavior", "place_level_layout", "define_dialogue"):
        return [mode]
    low = prompt.lower()
    # Any distinct arcade/genre game prompt routes to `gdscript_agent` so it builds a
    # real game instead of dropping a blue capsule onto the fixed 4x4 showcase room.
    game_words = (
        "runner",
        "flappy",
        "racing",
        "car",
        "shooter",
        "platformer",
        "snake",
        "tetris",
        "pong",
        "puzzle",
        "rubik",
        "cube",
        "arcade",
        "cyberpunk",
        "endless",
        "breakout",
        "collector",
        "controller",
        "platform",
        "2d",
        "game",
    )
    room_words = ("room", "level", "cave", "dungeon", "arena", "maze", "bridge", "corridor")
    beh_words = ("guard", "enemy", "goblin", "patrol", "chase", "attack", "fsm", "ai", "boss")
    dlg_words = ("dialogue", "talk", "npc", "merchant", "scout", "say", "warn", "story")
    if mode == "auto" and any(w in low for w in game_words) and not any(w in low for w in room_words):
        return ["gdscript_agent"]
    if any(w in low for w in room_words) or "map" in low or (
        any(w in low for w in beh_words) and any(w in low for w in dlg_words)
    ):
        return ["define_behavior", "create_entity", "place_level_layout", "define_dialogue"]
    if any(w in low for w in beh_words):
        return ["define_behavior", "create_entity"]
    return ["create_entity"]


_GDSCRIPT_FORBIDDEN = (
    "OS.execute",
    "OS.create_process",
    "OS.kill",
    "DirAccess",
    "FileAccess.WRITE",
    "HTTPRequest",
    "HTTPClient",
    "StreamPeer",
    "TCPServer",
    "PacketPeer",
    "WebSocket",
    "Expression",
    "ClassDB",
    "JavaScriptBridge",
    "Engine.get_singleton",
)


def _extract_gdscript(raw_text: str) -> str:
    text: str = raw_text.strip()
    if "```" in text:
        parts = text.split("```")
        if len(parts) >= 3:
            block: str = parts[1].strip()
            for prefix in ("gdscript", "gd"):
                if block.lower().startswith(prefix):
                    block = block[len(prefix) :].strip()
                    break
            text = block
    if not text.startswith("extends ") and not text.startswith("@tool"):
        raise ValueError("Generated output does not start with 'extends ...' or '@tool'")
    for bad in _GDSCRIPT_FORBIDDEN:
        if bad in text:
            raise ValueError(f"Blocked unsafe API in generated GDScript: {bad}")
    return text + "\n"


_SANDBOX_PROJECT_GODOT = (
    'config_version=5\n\n[application]\nconfig/name="APGE Sandbox"\n'
    'config/features=PackedStringArray("4.7")\n'
)


def _include_proc_kit(work_files: dict[str, str]) -> None:
    """Includes the shared procedural 3D art kit and MIT shader pack inside the sandbox."""
    kit_path = OUT_DIR / "proc_kit.gd"
    if kit_path.is_file():
        work_files["proc_kit.gd"] = kit_path.read_text(encoding="utf-8")
    shader_dir = OUT_DIR / "shaders"
    if shader_dir.is_dir():
        for sh in shader_dir.glob("*.gdshader"):
            work_files[f"shaders/{sh.name}"] = sh.read_text(encoding="utf-8")


def _run_scene_runtime_check(scene_file: str) -> tuple[bool, str]:
    """Runs the generated scene inside the locked-down Docker sandbox for 30 frames."""
    godot = check_godot.find_godot4()
    if godot is None:
        return False, "Godot 4.x not found"
    scene_path = OUT_DIR / scene_file
    work_files: dict[str, str] = {
        "project.godot": _SANDBOX_PROJECT_GODOT,
        scene_file: scene_path.read_text(encoding="utf-8"),
    }
    _include_proc_kit(work_files)
    gen_dir = OUT_DIR / "generated"
    if gen_dir.is_dir():
        for gd in gen_dir.glob("*.gd"):
            work_files[f"generated/{gd.name}"] = gd.read_text(encoding="utf-8")
    returncode, combined = sandbox.run_godot_sandboxed(
        godot,
        work_files,
        ["--quit-after", "30", f"res://{scene_file}"],
        timeout_s=30.0,
    )
    bad_markers: tuple[str, ...] = (
        "SCRIPT ERROR",
        "Parse Error",
        "ERROR:",
        "!is_inside_tree()",
        "out of bounds",
    )
    lines: list[str] = [ln for ln in combined.splitlines() if any(m in ln for m in bad_markers)]
    has_err: bool = returncode != 0 or bool(lines)
    unique: list[str] = []
    seen: set[str] = set()
    for ln in lines:
        if ln not in seen:
            seen.add(ln)
            unique.append(ln)
        if len(unique) >= 12:
            break
    return not has_err, "\n".join(unique)[:900]


def _check_gdscript_headless(script_rel: str) -> tuple[bool, str]:
    """Runs `--check-only` inside the locked-down Docker sandbox (never on host)."""
    godot = check_godot.find_godot4()
    if godot is None:
        return False, "Godot 4.x not found"
    script_path = OUT_DIR / script_rel
    work_files: dict[str, str] = {
        "project.godot": _SANDBOX_PROJECT_GODOT,
        script_rel: script_path.read_text(encoding="utf-8"),
    }
    _include_proc_kit(work_files)
    returncode, combined = sandbox.run_godot_sandboxed(
        godot,
        work_files,
        ["--check-only", "--script", f"res://{script_rel}"],
        timeout_s=30.0,
    )
    has_err: bool = (
        returncode != 0
        or "SCRIPT ERROR" in combined
        or "Parse Error" in combined
        or "ERROR:" in combined
    )
    return not has_err, combined[:800]


def _slug_from_prompt(prompt: str) -> str:
    cleaned: str = "".join(ch.lower() if ch.isalnum() else "_" for ch in prompt)
    words: list[str] = [w for w in cleaned.split("_") if w][:4]
    slug: str = "_".join(words) or "ai_script"
    return slug[:28]


def _set_main_scene(scene_file: str) -> None:
    """Updates `run/main_scene` in `project.godot` so pressing F5 launches the newest game."""
    proj_path: Path = OUT_DIR / "project.godot"
    if not proj_path.is_file():
        return
    lines: list[str] = proj_path.read_text(encoding="utf-8").splitlines()
    replaced: bool = False
    for i, line in enumerate(lines):
        if line.startswith("run/main_scene="):
            lines[i] = f'run/main_scene="res://{scene_file}"'
            replaced = True
            break
    if not replaced:
        lines.append(f'run/main_scene="res://{scene_file}"')
    proj_path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def _write_script_preview_scene(
    slug: str, script_rel: str, is_2d: bool = False, script_code: str = ""
) -> str:
    scene_name: str = f"{slug}_scene.tscn"
    if is_2d:
        tscn: str = (
            "[gd_scene load_steps=2 format=3]\n\n"
            f'[ext_resource type="Script" path="res://{script_rel}" id="1_ai"]\n\n'
            f'[node name="{slug}" type="Node2D"]\n'
            'script = ExtResource("1_ai")\n'
        )
    elif "Camera3D.new()" in script_code:
        # Script manages its own follow/orbit Camera3D; omit wrapper Camera3D so it cannot hijack view.
        tscn = (
            "[gd_scene load_steps=2 format=3]\n\n"
            f'[ext_resource type="Script" path="res://{script_rel}" id="1_ai"]\n\n'
            f'[node name="{slug}" type="Node3D"]\n'
            'script = ExtResource("1_ai")\n'
        )
    else:
        tscn = (
            "[gd_scene load_steps=3 format=3]\n\n"
            f'[ext_resource type="Script" path="res://{script_rel}" id="1_ai"]\n\n'
            '[sub_resource type="Environment" id="Environment_1"]\n'
            "background_mode = 1\n"
            "background_color = Color(0.06, 0.08, 0.12, 1)\n"
            "ambient_light_source = 2\n"
            "ambient_light_color = Color(0.6, 0.65, 0.78, 1)\n"
            "ambient_light_energy = 0.8\n\n"
            f'[node name="{slug}" type="Node3D"]\n'
            'script = ExtResource("1_ai")\n\n'
            '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]\n'
            'environment = SubResource("Environment_1")\n\n'
            '[node name="SunLight" type="DirectionalLight3D" parent="."]\n'
            "transform = Transform3D(0.819152, -0.40558, 0.40558, 0, 0.707107, 0.707107, -0.573576, -0.579228, 0.579228, 0, 6, 4)\n"
            "light_energy = 1.4\n\n"
            '[node name="Camera3D" type="Camera3D" parent="."]\n'
            "transform = Transform3D(1, 0, 0, 0, 0.906308, 0.422618, 0, -0.422618, 0.906308, 0, 2.2, 5.2)\n"
            "current = true\n"
        )
    (OUT_DIR / scene_name).write_text(tscn, encoding="utf-8")
    return scene_name


def _call_gdscript_llm(api_key: str, prompt_text: str, timeout_s: float = 45.0) -> tuple[str, str]:
    """Calls Gemini fallback chain and returns `(raw_text, finish_reason)`."""
    import urllib.error

    payload: dict[str, Any] = {
        "contents": [{"role": "user", "parts": [{"text": prompt_text}]}],
        "generationConfig": {"temperature": 0.15, "maxOutputTokens": 16384},
    }
    body: bytes = json.dumps(payload).encode("utf-8")
    raw_resp: dict[str, Any] | None = None
    for cand in gc.FALLBACK_MODELS:
        try:
            raw_resp = gc._call_model(cand, api_key, body, timeout_s)
            break
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError):
            continue
    if raw_resp is None:
        raise RuntimeError("All Gemini models unavailable for GDScript generation")
    cand0: dict[str, Any] = raw_resp["candidates"][0]
    text: str = cand0["content"]["parts"][0]["text"]
    return text, str(cand0.get("finishReason", "STOP"))


def _expand_game_spec(api_key: str, prompt: str, is_2d: bool, ref_notes: str) -> str:
    """Expands even a short casual prompt into a concrete Godot 4.7 game & camera spec."""
    dim = "2D" if is_2d else "3D"
    director_prompt = (
        f"You are a Game Design Director planning a polished Godot 4.7 {dim} game.\n"
        "Turn the user's request into a crisp 10-bullet implementation spec:\n"
        "- Camera setup (for 3D: follow camera_pivot + Camera3D with current=true, offset & look_at)\n"
        "- Exact player movement, jump/physics constants, and reachability math\n"
        "- Exact item/coin/enemy count and reachable coordinates above platforms\n"
        "- Visuals using ProcKit (`res://proc_kit.gd`) + `res://shaders/*.gdshader` + sky/lighting\n"
        "- Complete HUD, start/pause/win/gameover states, and full Restart\n\n"
        f"Reference notes:\n{ref_notes or 'Use standard Godot 4.7 CharacterBody3D/Node2D patterns.'}\n\n"
        f"User request: {prompt}"
    )
    try:
        spec, _ = _call_gdscript_llm(api_key, director_prompt, timeout_s=25.0)
        return spec.strip()[:2000]
    except RuntimeError:
        return prompt


def run_gdscript_agent(prompt: str, max_debug_rounds: int = 3) -> dict[str, Any]:
    """Generates, safety-checks, Godot-verifies, polishes, and self-debugs universal GDScript."""
    t0: float = time.monotonic()
    api_key: str = gc._load_env_key("GEMINI_API_KEY")
    if not api_key:
        raise RuntimeError("GEMINI_API_KEY is not set in env or .env")

    slug: str = _slug_from_prompt(prompt)
    is_2d: bool = _is_2d_prompt(prompt)
    root_type: str = "Node2D" if is_2d else "Node3D"
    gen_dir: Path = OUT_DIR / "generated"
    gen_dir.mkdir(parents=True, exist_ok=True)
    script_rel: str = f"generated/{slug}.gd"
    script_path: Path = OUT_DIR / script_rel

    trace: list[dict[str, Any]] = [
        {
            "step": "plan",
            "tools": [
                "search_godot_reference",
                "expand_game_spec",
                "load_skill_pack",
                "generate_skeleton",
                "quality_lint",
                "check_only",
                "runtime_30frames",
                "polish_pass",
            ],
            "is_2d": is_2d,
        }
    ]
    ref_notes: str = gc.search_godot_reference(prompt)
    trace.append({"step": "tool:search_godot_reference", "found": bool(ref_notes)})
    game_spec: str = _expand_game_spec(api_key, prompt, is_2d, ref_notes)
    trace.append({"step": "tool:expand_game_spec", "chars": len(game_spec)})

    skill_rules: str = skills_loader.load_skill_pack(is_2d)
    base_instruction: str = (
        "You are a senior Godot 4.7 GDScript game engineer.\n"
        f"Write ONE complete, polished, compact (<= 240 lines) GDScript file extending {root_type}.\n"
        "Use `ProcKit` (`res://proc_kit.gd`) helpers for 3D meshes instead of verbose manual mesh boilerplate.\n\n"
        f"{skill_rules}\n\n"
        f"Game Design Spec:\n{game_spec}\n\n"
        f"Original User Request: {prompt}"
    )
    current_prompt: str = base_instruction
    last_err: str = ""
    final_code: str = ""
    scene_file: str = ""

    for attempt in range(max_debug_rounds):
        text, finish_reason = _call_gdscript_llm(api_key, current_prompt, timeout_s=45.0)
        if finish_reason == "MAX_TOKENS":
            last_err = "Output truncated at MAX_TOKENS"
            trace.append({"step": "debug:truncated", "attempt": attempt, "error": last_err})
            current_prompt = (
                f"{base_instruction}\n\n"
                "Previous output was truncated at MAX_TOKENS. Keep the script compact (<= 260 lines) "
                "using helper functions so the entire file completes cleanly."
            )
            continue

        try:
            final_code = _extract_gdscript(text)
        except ValueError as exc:
            last_err = str(exc)
            trace.append({"step": "debug:safety_or_format", "attempt": attempt, "error": last_err})
            current_prompt = f"{base_instruction}\n\nPrevious output rejected: {last_err}. Fix strictly."
            continue

        lint_errors, lint_warnings = skills_loader.lint_gdscript_quality(final_code, is_2d)
        trace.append(
            {
                "step": "tool:quality_lint",
                "attempt": attempt,
                "errors": len(lint_errors),
                "warnings": lint_warnings,
            }
        )
        if lint_errors:
            last_err = "; ".join(lint_errors[:8])
            trace.append({"step": "debug:quality_lint", "attempt": attempt, "error": last_err[:240]})
            current_prompt = (
                f"{base_instruction}\n\n"
                f"Previous script failed static quality lint:\n{last_err}\n"
                f"Fix EVERY violation and return the complete corrected file:\n{final_code}"
            )
            continue

        script_path.write_text(final_code, encoding="utf-8")
        ok, diag = _check_gdscript_headless(script_rel)
        trace.append({"step": "tool:godot_check_only", "attempt": attempt, "passed": ok})
        if not ok:
            last_err = diag
            trace.append({"step": "debug:godot_syntax_error", "attempt": attempt, "error": diag[:240]})
            current_prompt = (
                f"{base_instruction}\n\n"
                f"Previous script failed Godot 4.7 --check-only with:\n{diag}\n"
                f"Fix EVERY error in this script and return the complete corrected file:\n{final_code}"
            )
            continue

        scene_file = _write_script_preview_scene(slug, script_rel, is_2d=is_2d, script_code=final_code)
        rt_ok, rt_diag = _run_scene_runtime_check(scene_file)
        trace.append({"step": "tool:godot_runtime_30frames", "attempt": attempt, "passed": rt_ok})
        if rt_ok:
            break
        last_err = rt_diag
        trace.append({"step": "debug:godot_runtime_error", "attempt": attempt, "error": rt_diag[:240]})
        current_prompt = (
            f"{base_instruction}\n\n"
            f"Previous script passed syntax check but FAILED when ACTUALLY RUN in Godot 4.7 for 30 frames:\n{rt_diag}\n"
            f"Fix EVERY runtime error (especially `!is_inside_tree()`, `BoxMesh` single surface, and null checks) "
            f"and return the complete corrected file:\n{final_code}"
        )
    else:
        raise RuntimeError(f"GDScript failed verification after {max_debug_rounds} attempts: {last_err}")

    # Phase B (3D polish pass): if 3D script didn't already use APGEProcKit, ask Gemini to enhance visuals
    # while keeping all verified gameplay intact; keep verified skeleton if polish fails.
    if not is_2d and "proc_kit.gd" not in final_code:
        polish_prompt = (
            f"{skill_rules}\n\n"
            "Upgrade this VERIFIED working 3D GDScript skeleton by replacing plain box/capsule placeholders "
            "with `const ProcKit: GDScript = preload(\"res://proc_kit.gd\")` builders "
            "(`build_stylized_character`, `build_lowpoly_tree`, `build_spinning_coin`, `build_goal_portal`, "
            "`build_floating_island`, `build_hover_craft`, etc.), adding `ProceduralSkyMaterial` sky, "
            "and ensuring smooth third-person follow camera (`camera.current = true`) and reachable items.\n"
            "Keep ALL gameplay, controls, scoring, and restart logic working. Keep under 280 lines.\n\n"
            f"Verified skeleton:\n{final_code}"
        )
        try:
            p_text, p_finish = _call_gdscript_llm(api_key, polish_prompt, timeout_s=45.0)
            if p_finish != "MAX_TOKENS":
                polished = _extract_gdscript(p_text)
                p_lint, _ = skills_loader.lint_gdscript_quality(polished, is_2d)
                if not p_lint:
                    script_path.write_text(polished, encoding="utf-8")
                    p_ok, _ = _check_gdscript_headless(script_rel)
                    p_scene = _write_script_preview_scene(slug, script_rel, is_2d=is_2d, script_code=polished)
                    p_rt_ok, _ = _run_scene_runtime_check(p_scene) if p_ok else (False, "")
                    trace.append({"step": "tool:polish_pass", "passed": p_ok and p_rt_ok})
                    if p_ok and p_rt_ok:
                        final_code = polished
                        scene_file = p_scene
                    else:
                        script_path.write_text(final_code, encoding="utf-8")
                        scene_file = _write_script_preview_scene(slug, script_rel, is_2d=is_2d, script_code=final_code)
        except (RuntimeError, ValueError):
            script_path.write_text(final_code, encoding="utf-8")
            trace.append({"step": "tool:polish_pass", "passed": False})

    verify: dict[str, Any] = _tool_verify_scene(scene_file)
    trace.append({"step": "tool:verify_scene", "scene": scene_file, "passed": verify.get("passed")})
    if not verify.get("passed", False):
        raise RuntimeError(f"Preview scene failed verification: {verify}")
    _set_main_scene(scene_file)

    # Security boundary (AGENTS.md Part 3 Item 3): `gdscript_agent` output is NEVER
    # rendered by `capture_screenshot.gd` outside the Docker sandbox.
    shot: dict[str, Any] = {
        "screenshot_saved": False,
        "path": "",
        "reason": "gdscript_agent screenshots disabled outside sandbox (no xvfb+llvmpipe image yet)",
    }
    trace.append(
        {
            "step": "tool:capture_screenshot",
            "saved": False,
            "reason": "skipped_unsandboxed_code_mode",
        }
    )

    elapsed_ms: float = round((time.monotonic() - t0) * 1000.0, 1)
    return {
        "ok": True,
        "summary": f"GDSCRIPT PASS — {scene_file} verified (0 errors)",
        "scene_file": scene_file,
        "metrics": {
            "godot_passed": True,
            "script_file": script_rel,
            "screenshot_saved": shot.get("screenshot_saved", False),
            "screenshot_path": shot.get("path", ""),
            "node_count": verify.get("node_count", 0),
            "null_refs": verify.get("null_refs", 0),
            "collision_errors": verify.get("collision_errors", 0),
            "latency_ms": elapsed_ms,
        },
        "trace": trace,
        "output": {
            "script_path": script_rel,
            "scene_file": scene_file,
            "screenshot": shot,
            "code": final_code,
        },
    }


def run_agent(prompt: str, mode: str = "auto", max_debug_rounds: int = 2) -> dict[str, Any]:
    """Executes the full Plan -> Tool Calls -> Compile -> Verify -> Self-Debug loop."""
    if mode == "gdscript_agent":
        return run_gdscript_agent(prompt)
    t0 = time.monotonic()
    plan = _decide_plan(prompt, mode)
    if plan == ["gdscript_agent"]:
        return run_gdscript_agent(prompt)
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

    shot: dict[str, Any] = _tool_capture_screenshot(manifest["scene_file"])
    trace.append(
        {
            "step": "tool:capture_screenshot",
            "saved": shot.get("screenshot_saved", False),
            "path": shot.get("path", ""),
        }
    )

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
            "screenshot_saved": shot.get("screenshot_saved", False),
            "screenshot_path": shot.get("path", ""),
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
            "screenshot": shot,
        },
    }
