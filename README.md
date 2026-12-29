# Game Engine — Adaptive Procedural Geometry Research & Platform

Low-end-hardware-first game engineering project executed **phase by phase** with evidence-gated milestones.

- **Target hardware:** Linux Mint 22.3, Ryzen 3 7320U (4C/8T), AMD Radeon 610M (RADV, Vulkan 1.4.318), ~7 GiB shared RAM, 1366×768@60Hz.
- **Primary track (Track A):** Rust + `ash` (Vulkan) + plain GLSL (`glslangValidator` → SPIR-V) + Rapier3D physics + Python CSV benchmark harness.
- **Deferred (gated):** Slang (revisit at Phase 6), Bullet (optional reference benchmark only), Track B (Godot 4 schema-driven AI layer), custom engine / fine-tuned model.
- **Explicitly excluded:** Rattle.

## Repository Layout

```text
Cargo.toml                 # Rust workspace (unsafe_code = deny, strict clippy lints)
crates/
  apge-bench/              # Benchmark runner + cave mesh + isolated `ash` Vulkan renderer
    build.rs               # Compiles shaders/*.vert,*.frag -> SPIR-V via glslangValidator
    src/
      adaptive.rs          # Adaptive per-chunk Mesh vs. SDF promotion policy (0 unsafe)
      main.rs              # CLI, metrics JSON, RSS sampling (0 unsafe)
      cave.rs              # Deterministic rocky cave mesh generator + math (0 unsafe)
      chunk.rs             # Fixed-size chunking, strict state machine, localized edits (0 unsafe)
      physics.rs           # Rapier3D per-chunk trimesh collision sync & raycasts (0 unsafe)
      safety.rs            # Hard resource budgets, queue shedding, recovery reports (0 unsafe)
      sdf.rs               # Analytic SDF carve + Marching Tetrahedra extractor (0 unsafe)
      vulkan.rs            # Headless Vulkan baseline (only module allowed to use unsafe)
shaders/
  cave.vert                # GLSL 450 vertex shader (MVP push constant)
  cave.frag                # GLSL 450 fragment shader (cave lighting + depth fog)
benchmarks/
  reproduce_all.sh         # One-command reproduction for all Track A phases (70 runs + previews)
  run_benchmark.py         # Crash-isolated, fsynced CSV benchmark harness
  analyze.py               # Pure-stdlib median/p95/p99 stats & SVG chart generator
  test_harness.py          # Unit & integration tests for harness safety
  results/                 # Generated CSV/PPM outputs (gitignored)
docs/
  RESULTS_PACKAGE.md       # Final Track A summary (Phases 0-9, commits, visuals, caveats)
  environment_report.txt   # Phase 0 hardware, driver, and toolchain audit
  phase7_comparison_report.md # Phase 7 Mesh vs. SDF comparison report (60 runs)
  phase7_latency_chart.svg # Phase 7 median vs. p95 latency chart
  phase8_adaptive_chart.svg # Phase 8 All-SDF vs. Adaptive Mesh+SDF chart
  planning/                # Dated planning PDFs (chronological)
```

## Quick Preview & Stats (Phase 2)

```bash
# Render with Khronos validation layers, print stats, save preview image
cargo run -- --case cave_baseline --frames 30 --stats --save-preview benchmarks/results/cave_preview.ppm

# Run 3 isolated release benchmark runs into CSV
python3 benchmarks/run_benchmark.py --cases cave_baseline --repeats 3 --profile release
```

## Phase Tracker (Track A)

- [x] **Phase 0:** Environment audit (`vulkaninfo`, `VK_LAYER_KHRONOS_validation`, `glslangValidator`, `rustc`, `environment_report.txt`)
- [x] **Phase 1:** Benchmark harness (Rust workspace + Python crash-isolated CSV runner + null/crash/timeout tests)
- [x] **Phase 2:** Deterministic mesh cave baseline (Vulkan + `ash` + 0 validation errors + GPU timestamps + RSS + PPM preview)
- [x] **Phase 3:** Fixed-size chunking & localized edits (strict state machine, boundary tests, 11.0x localized speedup)
- [x] **Phase 4:** Rapier3D collision integration (version-synced trimesh colliders, raycast correctness, 0.086 ms single-chunk sync)
- [x] **Phase 5:** Memory/safety budgets & failure recovery (`BudgetPolicy`, `SafetyGuard`, queue flood shed 184/200 cleanly)
- [x] **Phase 6:** Small SDF carve-and-extract experiment (Marching Tetrahedra, eval vs. extract split, Vulkan preview captured)
- [x] **Phase 7:** Mesh vs. SDF comparison report (60 isolated runs, median/p95/p99, SVG chart — GO for narrow Phase 8)
- [x] **Phase 8:** Adaptive per-chunk policy (5.26x speedup & 69% fewer triangles vs. all-SDF on 16-chunk mixed workload)
- [x] **Phase 9:** Publication-quality results package (`docs/RESULTS_PACKAGE.md` + `benchmarks/reproduce_all.sh`)

## Track B — Schema-Driven Godot 4 Platform

> **Security & Safety Note (Code Mode vs. Schema Mode):**
> - **Schema Mode (`auto` / `full_scene`)** is the **default and preferred path** — AI fills strict bounded JSON schemas, and our deterministic compiler emits zero AI-written code.
> - **Code Mode (`gdscript_agent`)** is an **accepted exception** that lets the LLM write GDScript directly. It is **NOT equivalent in safety** to Schema Mode. Headless verification runs inside a fail-closed Docker sandbox (`track_b/sandbox.py`: `--network=none --read-only --cap-drop=ALL --security-opt=no-new-privileges --memory=512m --pids-limit=64`), plus a substring pre-filter (defense-in-depth only, not a sandbox).

- [x] **Step 1:** Strict bounded v1 JSON Schemas (`create_entity`, `define_behavior`, `place_level_layout`, `define_dialogue`), pure-stdlib validator with cross-field checks, and reference fixtures (`track_b/`)
- [x] **Step 2:** Deterministic compiler (`track_b/compiler.py`: validated JSON → Godot 4 `format=3` `.tscn` + static data, zero generated code)
- [x] **Step 3:** Headless verification script & test suite (`track_b/godot_verify.gd`, `track_b/test_compiler.py`) — *auto-runs `godot4 --headless` once Godot 4.x is installed*
- [x] **Step 4:** Gemini API constrained-JSON client (`track_b/gemini_client.py`, env-only `GEMINI_API_KEY`) + Godot 4 tracker (`track_b/check_godot.py`)
- [x] **Step 5:** Live end-to-end demo passed (`track_b/run_demo.py`: Gemini → validator → compiler → Godot 4.7.2 headless verify, `114` nodes, `0` errors)
- [ ] **Step 6:** Minimal production API hosting (gated on real usage)
