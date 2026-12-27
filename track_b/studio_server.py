#!/usr/bin/env python3
"""Localhost-only Track B AI Studio (Prompt -> Gemini -> Validator -> Compiler -> Godot 4 verify).

Security invariants:
- Binds strictly to `127.0.0.1` (never exposed to network).
- `GEMINI_API_KEY` stays strictly server-side (read from env / `.env`).
- Strict request size limit (16 KiB), prompt length limit (1000 chars), and allowlisted modes.
- Subprocess invocations use `shell=False` only.
"""

from __future__ import annotations

import json
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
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
MAX_BODY_BYTES = 16_384
MAX_PROMPT_CHARS = 1_000
ALLOWED_MODES = (
    "full_scene",
    "create_entity",
    "define_behavior",
    "place_level_layout",
    "define_dialogue",
)

STUDIO_HTML = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>APGE Track B — AI Studio</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; font-family: ui-sans-serif, system-ui, sans-serif; background: #0d1117; color: #e6edf3; }
  .wrap { max-width: 960px; margin: 28px auto; padding: 0 20px; }
  h1 { font-size: 20px; margin: 0 0 6px; }
  .sub { color: #8b949e; font-size: 13px; margin-bottom: 20px; }
  .card { background: #161b22; border: 1px solid #30363d; border-radius: 10px; padding: 18px; margin-bottom: 16px; }
  label { display: block; font-size: 12px; color: #8b949e; margin-bottom: 6px; }
  select, textarea, button { font: inherit; border-radius: 8px; border: 1px solid #30363d; }
  select { background: #0d1117; color: #e6edf3; padding: 8px 10px; width: 240px; margin-bottom: 12px; }
  textarea { width: 100%; box-sizing: border-box; min-height: 92px; background: #0d1117; color: #e6edf3; padding: 10px; resize: vertical; }
  .row { display: flex; gap: 10px; align-items: center; margin-top: 12px; flex-wrap: wrap; }
  button { padding: 9px 16px; cursor: pointer; background: #238636; color: #fff; border-color: #2ea043; font-weight: 600; }
  button.sec { background: #21262d; border-color: #30363d; color: #c9d1d9; }
  button:disabled { opacity: 0.55; cursor: wait; }
  .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; }
  .stat { background: #0d1117; border: 1px solid #30363d; border-radius: 8px; padding: 10px; }
  .stat .k { font-size: 11px; color: #8b949e; }
  .stat .v { font-size: 16px; font-family: ui-monospace, monospace; margin-top: 4px; color: #58a6ff; }
  pre { background: #0d1117; border: 1px solid #30363d; border-radius: 8px; padding: 12px; overflow: auto; max-height: 360px; font-size: 12px; }
  .ok { color: #3fb950; font-weight: 600; }
  .err { color: #f85149; font-weight: 600; }
</style>
</head>
<body>
<div class="wrap">
  <h1>APGE Track B — Schema-Driven AI Studio</h1>
  <div class="sub">Prompt &rarr; Gemini (constrained JSON) &rarr; Validator &rarr; Deterministic Compiler &rarr; Godot 4.7.2 Headless Verify (key stays local in .env)</div>

  <div class="card">
    <label for="mode">Generation Mode</label>
    <select id="mode">
      <option value="full_scene">full_scene (Entity + FSM + Level + Dialogue &rarr; .tscn)</option>
      <option value="create_entity">create_entity</option>
      <option value="define_behavior">define_behavior</option>
      <option value="place_level_layout">place_level_layout</option>
      <option value="define_dialogue">define_dialogue</option>
    </select>
    <label for="prompt">Prompt (describe the room, enemy, behavior, or dialogue)</label>
    <textarea id="prompt" maxlength="1000" placeholder="Example: Create an 8x8 cave room with a rock bridge over water, a fast goblin sentry patrolling near the center, and a miner warning dialogue."></textarea>
    <div class="row">
      <button id="genBtn">Generate &amp; Verify</button>
      <button id="launchBtn" class="sec">Open Last Scene in Godot 4.7.2</button>
      <span id="status"></span>
    </div>
  </div>

  <div class="card" id="metricsCard" hidden>
    <div class="grid" id="metrics"></div>
  </div>

  <div class="card" id="outCard" hidden>
    <label>Validated JSON Output</label>
    <pre id="jsonOut"></pre>
  </div>
</div>
<script>
const genBtn = document.getElementById('genBtn');
const launchBtn = document.getElementById('launchBtn');
const statusEl = document.getElementById('status');
const metricsCard = document.getElementById('metricsCard');
const metricsEl = document.getElementById('metrics');
const outCard = document.getElementById('outCard');
const jsonOut = document.getElementById('jsonOut');

function showStats(obj) {
  metricsEl.textContent = '';
  for (const [k, v] of Object.entries(obj)) {
    const box = document.createElement('div');
    box.className = 'stat';
    const ke = document.createElement('div');
    ke.className = 'k';
    ke.textContent = k;
    const ve = document.createElement('div');
    ve.className = 'v';
    ve.textContent = String(v);
    box.appendChild(ke);
    box.appendChild(ve);
    metricsEl.appendChild(box);
  }
  metricsCard.hidden = false;
}

genBtn.addEventListener('click', async () => {
  const mode = document.getElementById('mode').value;
  const prompt = document.getElementById('prompt').value.trim();
  if (!prompt) { statusEl.className = 'err'; statusEl.textContent = 'Enter a prompt first.'; return; }
  genBtn.disabled = true;
  statusEl.className = '';
  statusEl.textContent = 'Generating & verifying...';
  try {
    const res = await fetch('/api/generate', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ mode, prompt })
    });
    const data = await res.json();
    if (!res.ok || !data.ok) {
      statusEl.className = 'err';
      statusEl.textContent = data.error || 'Generation failed';
      return;
    }
    statusEl.className = 'ok';
    statusEl.textContent = data.summary;
    showStats(data.metrics);
    jsonOut.textContent = JSON.stringify(data.output, null, 2);
    outCard.hidden = false;
  } catch (e) {
    statusEl.className = 'err';
    statusEl.textContent = 'Network error talking to local studio server.';
  } finally {
    genBtn.disabled = false;
  }
});

launchBtn.addEventListener('click', async () => {
  const res = await fetch('/api/launch', { method: 'POST' });
  const data = await res.json();
  statusEl.className = data.ok ? 'ok' : 'err';
  statusEl.textContent = data.message;
});
</script>
</body>
</html>
"""


def validate_studio_request(payload: Any) -> tuple[str, str]:
    if not isinstance(payload, dict):
        raise ValueError("request body must be a JSON object")
    mode = payload.get("mode", "")
    prompt = payload.get("prompt", "")
    if mode not in ALLOWED_MODES:
        raise ValueError(f"unsupported mode: {mode!r}")
    if not isinstance(prompt, str):
        raise ValueError("prompt must be a string")
    prompt = prompt.strip()
    if not prompt:
        raise ValueError("prompt must not be empty")
    if len(prompt) > MAX_PROMPT_CHARS:
        raise ValueError(f"prompt exceeds {MAX_PROMPT_CHARS} chars")
    return mode, prompt


def _ensure_project_godot(scene_name: str) -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    proj = (
        "config_version=5\n\n"
        "[application]\n"
        'config/name="APGE Track B Studio Demo"\n'
        f'run/main_scene="res://{scene_name}"\n'
        'config/features=PackedStringArray("4.7")\n'
    )
    (OUT_DIR / "project.godot").write_text(proj, encoding="utf-8")


def _run_godot_verify(scene_path: Path) -> dict[str, Any]:
    godot = check_godot.find_godot4()
    if godot is None:
        return {"godot_found": False, "passed": False}
    proc = subprocess.run(
        [
            str(godot),
            "--headless",
            "--path",
            str(OUT_DIR),
            "--script",
            str(VERIFY_GD),
            "--",
            f"res://{scene_path.name}",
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
    return {"passed": proc.returncode == 0, "exit_code": proc.returncode}


def execute_generation(mode: str, prompt: str) -> dict[str, Any]:
    t0 = time.monotonic()
    if mode != "full_scene":
        output = gc.generate_validated(mode, prompt)
        gc.log_validated_pair(LOG_PATH, mode, prompt, output)
        elapsed_ms = round((time.monotonic() - t0) * 1000.0, 1)
        return {
            "ok": True,
            "summary": f"PASS — validated {mode} in {elapsed_ms} ms",
            "metrics": {
                "schema": mode,
                "validated": "true",
                "latency_ms": elapsed_ms,
                "script_refs_emitted": 0,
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
    _ensure_project_godot(manifest["scene_file"])
    verify = _run_godot_verify(OUT_DIR / manifest["scene_file"])
    elapsed_ms = round((time.monotonic() - t0) * 1000.0, 1)

    return {
        "ok": True,
        "summary": (
            f"PASS — compiled {manifest['scene_file']} & Godot verified={verify.get('passed', False)}"
        ),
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


class StudioHandler(BaseHTTPRequestHandler):
    def _send_json(self, code: int, payload: dict[str, Any]) -> None:
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        if self.path not in ("/", "/index.html"):
            self._send_json(404, {"ok": False, "error": "not found"})
            return
        raw = STUDIO_HTML.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_POST(self) -> None:
        if self.path == "/api/launch":
            godot = check_godot.find_godot4()
            if godot is None:
                self._send_json(500, {"ok": False, "message": "Godot 4.x not found"})
                return
            subprocess.Popen(
                [str(godot), "--path", str(OUT_DIR)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                shell=False,
            )
            self._send_json(200, {"ok": True, "message": "Launched scene in Godot 4.7.2."})
            return

        if self.path != "/api/generate":
            self._send_json(404, {"ok": False, "error": "not found"})
            return

        length_hdr = self.headers.get("Content-Length", "0")
        try:
            length = int(length_hdr)
        except ValueError:
            self._send_json(400, {"ok": False, "error": "invalid Content-Length"})
            return
        if length <= 0 or length > MAX_BODY_BYTES:
            self._send_json(400, {"ok": False, "error": "request body size out of bounds"})
            return

        try:
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            mode, prompt = validate_studio_request(payload)
        except (ValueError, UnicodeDecodeError) as exc:
            self._send_json(400, {"ok": False, "error": str(exc)})
            return

        try:
            result = execute_generation(mode, prompt)
            self._send_json(200, result)
        except (RuntimeError, tv.ValidationError) as exc:
            self._send_json(500, {"ok": False, "error": str(exc)})

    def log_message(self, format: str, *args: Any) -> None:
        # Keep stdout clean without logging prompts.
        return


def main() -> int:
    host = "127.0.0.1"
    port = 8765
    server = ThreadingHTTPServer((host, port), StudioHandler)
    print(f"APGE Track B AI Studio running at http://{host}:{port}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
