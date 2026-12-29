# AGENTS.md — APGE & Schema-Driven Game Platform

## PART 1 — MASTER PROMPT (persistent project context, use in every session)

You are working on `SURYA00714/game-engine`, a solo-developer research + engineering
project with two tracks. Read this whole section before touching any code.

### Project identity
- **Track A (research foundation):** a Rust + ash (Vulkan) + rapier3d benchmark suite
  investigating whether adaptive geometry representation (mesh vs. SDF, chunked,
  budgeted) reduces total compute on low-end integrated-GPU hardware, without just
  lowering visual settings. Target hardware: AMD Ryzen 3 7320U (4C/8T), integrated
  Radeon 610M, ~7.1 GiB shared RAM, Linux Mint. Every claim must be measured on this
  hardware, not assumed.
- **Track B (development platform):** a Godot 4.7.2 editor plugin ("APGE AI Studio")
  where an LLM (currently Gemini via `.env GEMINI_API_KEY`) either (a) fills strict
  bounded JSON schemas that a deterministic compiler turns into `.tscn` scenes
  ("Schema Mode"), or (b) writes GDScript directly under constraints ("Code Mode",
  `gdscript_agent`).

### Non-negotiable rules for every change you make
1. **No claim without a reproducible artifact.** Never report a test as passing,
   a benchmark as measured, or a scene as verified unless you can show the exact
   command and its raw, unedited output. Do not summarize test results into a table
   before showing the raw log at least once.
2. **`unsafe` stays denied** outside `vulkan.rs`. Any new `unsafe` block anywhere else
   is a defect, not a style choice — flag it, don't quietly add it.
3. **AI never writes code without constraint.** Schema Mode is the default and
   preferred path. `gdscript_agent` (Code Mode) is a known, accepted exception to the
   "AI never writes code" principle — but it is NOT equivalent in safety, and must
   never be treated as equally safe in any documentation or summary you write.
4. **Say what's NOT done as clearly as what is.** Every status report must include a
   "not yet verified / not yet built" section at least as prominent as the "done"
   section. A report that only lists successes is to be treated as incomplete, and
   you should revise it to include what's missing before presenting it.
5. **Low-end-hardware defaults are enforced by the compiler, not by convention.**
   Any new entity/behavior/level type added to Track B's schema must come with
   compiler-side defaults for `lod_tier`, `collision_mode`, `shadow_caster`, and
   `max_draw_distance_m` — never left to the AI or the user to specify correctly.

### Current honest state (as of the last report received, unverified by a third party)
- Track A: Phases 0–9 reportedly complete, gated, and measured (hardware audit through
  one-command reproducibility). Headline result: adaptive mesh+SDF chunking 5.26×
  faster and 69% fewer triangles than all-SDF on a 16-chunk mixed workload; heightfield
  mesh ~60× faster than SDF per-chunk, which is *why* the adaptive policy stays narrow.
- Track B: Schema Mode and Code Mode both reportedly working; real Godot 4.7.2 headless
  runtime checks (not just internal unit tests) reportedly exist via `studio_cli.py`
  and `godot_verify.gd`.
- Known, admitted gaps: `gdscript_agent`'s denylist is a substring check, not a sandbox;
  no automated visual/screenshot verification exists yet; no complete playable vertical
  slice exists yet (only isolated generated objects); Step 6 (cloud hosting) and Step 7
  (fine-tuning) are not started.

---

## PART 2 — CURRENT TASK PROMPT (what to build/edit right now)

Work through these in order. Do not start the next item until the current one has a
raw, reproducible artifact attached (log output, diff, or screenshot file path) — not
a description of what you did.

### 1. Fix the `gdscript_agent` sandboxing gap (security, do this first)
The current denylist is a substring check against `OS.execute`, `HTTPRequest`,
`FileAccess.WRITE` and is bypassable via string concatenation, `Expression`,
`call()`/reflection, or unlisted classes like `DirAccess`. Replace or wrap it with one
of:
- Run generated GDScript's headless check (`godot4 --headless --check-only` and the
  10-frame runtime check) inside a process with no filesystem access outside a
  disposable temp directory and no network access (container, `firejail`, or OS-level
  sandboxing — pick whichever is available on Linux Mint without heavy setup cost).
- If true sandboxing isn't feasible this week, hard-disable `gdscript_agent` for
  anything other than your own local, manual use, and say so explicitly in the
  project's README, not just in an internal report.
Produce: the exact sandbox mechanism used, and a test showing a deliberately malicious
generated script (e.g. one that tries `DirAccess.remove_absolute()` on a file outside
the sandbox) being blocked, with raw output.

### 2. Add real visual verification
Headless runtime checks catch crashes, not "does it look right." Add a step that
captures at least one real screenshot per generated scene (Godot has a documented way
to do this headlessly) and saves it alongside the scene's other artifacts. Produce:
one real screenshot file from a freshly generated scene, with its file path.

### 3. Clean up `track_b/demo_output/`
Remove or clearly archive scratch files (`create_a_3d_rubriks.gd`, `create_a_3d_oval.gd`,
`square.json`, `prop_square_01_view.tscn`), and resolve the untracked
`create_a_3d_rubik.gd.uid` (either `.gitignore` it alongside the other Godot-generated
files, or commit it deliberately — state which and why). Produce: `git status` output
before and after.

### 4. Build one complete, focused vertical slice
Stop generating isolated standalone shapes. Build one small, complete scene with at
least: a player-controllable entity, one interactive object, and one win/lose or
score condition — using Schema Mode end to end (natural language request → schema →
compiler → headless verify → screenshot). Produce: the natural-language prompt used,
the generated schema JSON, the compiled `.tscn`, the headless verification log, and
the screenshot.

### 5. Resolve the Godot-headless-verification question definitively
State plainly, with evidence either way: is `godot_verify.gd` actually being run
against a real installed Godot 4.7.2 binary right now, or is "verified" still only
referring to Python-side unit tests checking the compiler's own output format? Produce
the exact command used and its raw output.

### 6. Write the next status report using this template, not a new format
```
WHAT WORKS (with raw command + raw output for each claim)
WHAT DOESN'T WORK YET (as prominent as the above)
WHAT CHANGED SINCE LAST REPORT
OPEN QUESTIONS / THINGS I'M NOT SURE ABOUT
```

---

## PART 3 — CURRENT TASK PROMPT (next gated step, do not skip ahead)

Items 1-6 from Part 2 are done and reported. This round closes the specific gaps that
report surfaced — three of them are security-relevant and come first. Do not mark any
item done without the raw command + raw output required below; a description of what
you did is not evidence.

### 1. Re-run the malicious-script test so it actually exercises the sandbox, not the prefilter
The last test was blocked by the substring prefilter (`PREFILTER: BLOCKED`) before it
ever reached Docker — so the Docker isolation itself has never actually been proven to
stop anything. Write a test payload that evades the current `_GDSCRIPT_FORBIDDEN`
prefilter (e.g. build the class name at runtime via string concatenation, or invoke
through `Expression.execute()` / `call()`/reflection instead of a literal
`DirAccess.remove_absolute(...)` call) and run it through the full pipeline with the
prefilter temporarily left in place. Produce: the exact payload used, confirmation it
was NOT caught by the prefilter (i.e. it reached the container), and the resulting
`HOST_CANARY_SURVIVED` value plus any sandbox-level denial message. If the canary does
not survive, this is a real finding — stop and report it before continuing to item 2,
not after.

### 2. Run the network-exfiltration test that was left untested
`HTTPClient.connect_to_host()` returning `0` synchronously inside `--network=none` was
flagged but not actually tested end to end. Write a script that attempts a full
`poll()`-loop HTTP or DNS exfiltration attempt (not just the connect call) against an
external host or a local listener set up outside the container, run it inside the
sandbox, and report whether any bytes actually leave the container. Produce: the exact
script, the exact command, and raw output showing success or failure of the
exfiltration attempt.

### 3. Move screenshot capture inside the sandbox
Right now `capture_screenshot.gd` runs unsandboxed on the host because `--headless`
can't rasterize. Get `xvfb` + `llvmpipe` (software Vulkan/GL) working *inside* the same
`--network=none`, `--read-only`, `--cap-drop=ALL` container used for verification, so
the full pipeline — check, run, screenshot — stays inside one consistent sandbox
boundary for both Schema Mode and `gdscript_agent` output. If `llvmpipe` performance or
compatibility makes this impractical, the fallback is: `gdscript_agent` output never
gets a screenshot taken outside the sandbox, full stop — state clearly which outcome
you landed on and why.

### 4. Hard-clamp low-end optimization fields in the compiler
`cavern_chamber_01` shipped with `shadow_caster: true` and `max_draw_distance_m: 100.0`
on an entity, straight from Gemini's output, unclamped. Edit `track_b/compiler.py` so
`shadow_caster`, `max_draw_distance_m`, `lod_tier`, and `collision_mode` are clamped to
project-defined low-end ceilings regardless of what the schema JSON contains — the
compiler overrides, it does not just validate. Produce: a before/after diff of the
compiled `.tscn` for the same prompt, showing the unclamped value going in and the
clamped value coming out.

### 5. Commit `AGENTS.md` to `main`
It currently sits untracked. Add and commit it at the repo root. Produce: `git log -1
-- AGENTS.md` showing it's tracked.

### 6. Report using the same required template as before
`WHAT WORKS` / `WHAT DOESN'T WORK YET` / `WHAT CHANGED SINCE LAST REPORT` / `OPEN
QUESTIONS`. If item 1 or item 2 reveals that the sandbox does NOT actually hold under a
real bypass attempt, that finding goes at the top of `WHAT DOESN'T WORK YET`, not
buried — a broken security boundary is the most important thing in the whole report if
it happens.
