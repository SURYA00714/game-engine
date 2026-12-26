# APGE & Schema-Driven Game Platform — End-to-End Engineering Report

**Repository:** `SURYA00714/game-engine`  
**Hardware Baseline:** AMD Ryzen 3 7320U (4C/8T) · Integrated AMD Radeon 610M (`RADV`, Mesa `25.2.8`, Vulkan `1.4.318`) · `7.1 GiB` Shared RAM · Linux Mint 22.3 (`7.0.0-30-generic`)  
**Toolchain:** `rustc 1.98.1` · `ash 0.38` · `rapier3d 0.22` · `glslangValidator 11:15.1.0` · `VK_LAYER_KHRONOS_validation 1.3.275` · `Python 3.12.3`

---

## 1. Executive Summary & Core Value Delivered

This project solves two distinct problems without compromising low-end hardware:

1. **Track A (Research Foundation — Phases 0–9 Complete):** Proved with repeatable, isolated measurements on integrated graphics that **adaptive per-chunk representation** (defaulting to fast heightfield meshes and promoting only deep volumetric pockets to SDF under hard resource budgets) achieves a **`5.26×` speedup** (`2.854 ms` vs. `15.024 ms`) and **`69.0%` fewer triangles** (`12,744` vs. `41,080` tris) on a 16-chunk mixed workload—while keeping **zero Vulkan validation errors**, **zero panics**, and **memory under `56 MiB` RSS**.
2. **Track B (AI Development Platform — Steps 1–3 Complete):** Built a strict **schema → deterministic validator → Godot 4 `.tscn` compiler** pipeline where AI/user inputs never write code and never touch the engine directly, while low-end optimization defaults (`cast_shadow`, `visibility_range_end`, primitive collision shapes) are enforced by construction.

---

## 2. Track A — What We Built, Why, How, and Measured Values

### Phase 0 — Hardware, Driver & Toolchain Audit (`4da57ec`)
- **Why:** Never assume GPU features, driver support, or disk headroom on constrained hardware.
- **How:** Audited OS, CPU, RAM, disk, Mesa/Vulkan packages, `vulkaninfo --summary`, `VK_LAYER_KHRONOS_validation`, and `glslangValidator`; sorted planning PDFs into `docs/planning/` and recorded [environment_report.txt](file:///home/jai/Downloads/game%20engine/docs/environment_report.txt).
- **Catch:** Initial audit caught a `100%` full disk (`204M` free) and missing validation/shader packages before a single line of code was compiled.

### Phase 1 — Crash-Isolated Benchmark Harness (`7e95a69`)
- **Why:** Performance claims without repeatable, crash-safe measurements are guesses.
- **How:** Created a strict Rust workspace ([Cargo.toml](file:///home/jai/Downloads/game%20engine/Cargo.toml)) denying `unsafe_code`, `clippy::all`, `unwrap_used`, `expect_used`, and `panic`. Paired `apge-bench` with [run_benchmark.py](file:///home/jai/Downloads/game%20engine/benchmarks/run_benchmark.py) (`shell=False`, allowlisted case names, hard timeouts, strict JSON validation rejecting `NaN`/`Inf`, and `flush()` + `os.fsync()` per CSV row).
- **Measured:** `3/3` harness safety tests pass (`null`, `self_crash`, `self_timeout` preserve prior CSV rows with blank metrics on failed rows).

### Phase 2 — Headless Vulkan Rocky Cave Baseline (`a91ce04`, `a562f3b`)
- **Why:** Establish an honest, validation-clean rendering baseline on `AMD Radeon 610M` before any optimization.
- **How:** Isolated all `unsafe` Vulkan calls inside [vulkan.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/vulkan.rs) with `// SAFETY:` invariants, plain GLSL 450 shaders ([cave.vert](file:///home/jai/Downloads/game%20engine/shaders/cave.vert), [cave.frag](file:///home/jai/Downloads/game%20engine/shaders/cave.frag)) compiled via `glslangValidator` in [build.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/build.rs), deterministic procedural cave mesh ([cave.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/cave.rs)), GPU timestamp queries, and `.ppm` readback preview.
- **Measured:** `4,608` vertices / `9,120` triangles at `1280×720`:
  - **Debug validation:** `val_errors = 0`, `val_warnings = 0`
  - **Release (10 runs):** CPU `1.134 ms` median (`p95 = 1.171 ms`), GPU `0.761 ms` median, `56,230 KiB` RSS (`84.9%` lit rock pixels).

![Phase 2 Vulkan Rocky Cave Baseline (1280x720, 0 validation errors)](images/cave_preview.png)

### Phase 3 — Fixed-Size Spatial Chunking & Localized Edits (`06adc9a`)
- **Why:** Rebuilding an entire world for a small local edit wastes CPU and stalls frame times.
- **How:** Implemented [chunk.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/chunk.rs) (`0` `unsafe`) with floor-division `world_to_chunk`, a strict state machine (`Clean -> Dirty -> Queued -> Rebuilding -> Committed -> Clean`), halo-padded edit AABBs, and per-chunk monotonic `version` counters.
- **Measured:** Boundary tests pass for center (`1` chunk), face (`2`), edge (`4`), and corner (`8`) edits. On a `4×4×4` (`64`-chunk) grid, 4 localized edits rebuilt **`15`** chunks (`0.183 ms` total) vs. `256` full-world rebuilds (**`11.0×` speedup**); release median **`0.046 ms/edit`** (`p95 = 0.055 ms`).

### Phase 4 — Rapier3D Version-Synced Collision (`aae168e`)
- **Why:** Destructible geometry is broken if physics raycasts/collisions lag behind or rebuild untouched chunks.
- **How:** Integrated `rapier3d 0.22` as the single primary physics engine in [physics.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/physics.rs) (`0` `unsafe`), rebuilding trimesh colliders strictly when `chunk.version` advances and purging stale handles.
- **Measured:** Initial `64`-collider build took `5.052 ms`; single-chunk post-edit sync took **`0.089 ms` median** (`p95 = 0.122 ms`, `~57×` cheaper), `8,330 KiB` RSS, with downward raycasts verified to hit lower after carving.

### Phase 5 — Hard Resource Budgets & Failure Recovery (`95f0408`)
- **Why:** Shared-RAM integrated GPUs crash or thrash swap if edit queues or memory grow unbounded.
- **How:** Implemented `BudgetPolicy`, `SafetyGuard`, and `RecoveryReport` in [safety.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/safety.rs) (`0` `unsafe`) enforcing RSS ceilings, queue depth caps, active chunk limits, and per-tick rebuild caps.
- **Measured:** Under a `200`-edit flood (`max_queue_depth = 16`, `max_rebuilds_per_tick = 8`), `SafetyGuard` admitted `16`, cleanly shed **`184`** excess edits, kept peak RSS at **`3,742 KiB`**, and completed in **`3.963 ms` median**.

### Phase 6 — Analytic SDF Carve & Marching Tetrahedra (`5cfdbbe`)
- **Why:** Measure SDF cost honestly instead of assuming it beats triangle meshes.
- **How:** Built an analytic undulating rock slab SDF + boolean sphere carve + watertight **Marching Tetrahedra** extractor in [sdf.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/sdf.rs) (`0` `unsafe`, zero Slang needed) with separate evaluation and extraction timers, plus Vulkan preview rendering.
- **Measured (`24³` = `15,625` samples):** `eval_ms = 0.278 ms`, `extract_ms = 2.513 ms` (**~90%** of cost is CPU extraction + gradient normals), `18,612` verts / `6,204` tris; release median **`2.718 ms`** (`p95 = 3.773 ms`), GPU render **`0.178 ms`** (`val_errors = 0`).

![Phase 6 Vulkan Carved SDF Rock Block (1280x720, Marching Tetrahedra, 0 validation errors)](images/sdf_preview.png)

### Phase 7 — Mesh vs. SDF Comparison Report (`cca292f`)
- **Why:** Gate Phase 8 on hard repeated data rather than intuition.
- **How:** Built pure-stdlib [analyze.py](file:///home/jai/Downloads/game%20engine/benchmarks/analyze.py) computing median, p95, p99, min, max, RSS, and SVG charts across all cases.
- **Conclusion:** Heightfield mesh chunking is **~60× faster** (`0.046 ms` vs. `2.718 ms`) and produces **12× fewer triangles** (`512` vs. `6,204` tris/chunk), while SDF uniquely supports true 3D overhangs and cavities. This justified a **narrow Phase 8 adaptive policy**.

![Phase 7 Wall Latency Comparison (Median vs p95 across all Track A cases)](phase7_latency_chart.svg)

### Phase 8 — Adaptive Per-Chunk Policy (`ce3b0ec`)
- **Why:** Get SDF topological freedom where needed without paying SDF cost everywhere.
- **How:** Implemented `ChunkRepr::{Mesh, Sdf}` and `AdaptivePolicy` in [adaptive.rs](file:///home/jai/Downloads/game%20engine/crates/apge-bench/src/adaptive.rs) (`0` `unsafe`) on a 16-chunk mixed workload (`14` shallow/untouched + `2` deep volumetric carves, capped by `max_sdf_chunks`).
- **Measured:**
  - **All-SDF (`16 SDF`):** `15.024 ms`, `41,080` triangles
  - **Adaptive (`14 Mesh + 2 SDF`):** **`2.854 ms`** (`2.251 ms` median in isolated suite), **`12,744` triangles**
  - **Net Value:** **`5.26×` faster** and **`69.0%` fewer triangles**.

![Phase 8 All-SDF vs Adaptive Mesh+SDF Latency and Triangle Comparison](phase8_adaptive_chart.svg)

### Phase 9 — One-Command Reproducibility (`a0e5fb3`)
- **What:** Added [reproduce_all.sh](file:///home/jai/Downloads/game%20engine/benchmarks/reproduce_all.sh) and [RESULTS_PACKAGE.md](file:///home/jai/Downloads/game%20engine/docs/RESULTS_PACKAGE.md).
- **Verified End-to-End (`reproduce_all.sh`):** `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` (`0` warnings), `21/21` Rust unit tests, `3/3` Python harness tests, `2` Vulkan validation previews (`0` errors), and **`70/70` isolated release runs** (`skipped_non_ok = 0`):

| Case | n | Median ms | p95 ms | p99 ms | GPU ms | RSS KiB | Tris |
|---|---:|---:|---:|---:|---:|---:|---:|
| `adaptive_policy` | 10 | 2.251 | 2.748 | 2.766 | 0.000 | 3708 | 12744 |
| `cave_baseline` | 10 | 1.134 | 1.171 | 1.184 | 0.761 | 56230 | 9120 |
| `chunk_edit` | 10 | 0.046 | 0.055 | 0.055 | 0.000 | 3788 | 7680 |
| `null` | 10 | 10.101 | 10.170 | 10.170 | 0.000 | 2588 | 0 |
| `physics_sync` | 10 | 0.089 | 0.122 | 0.133 | 0.000 | 8330 | 512 |
| `safety_stress` | 10 | 3.963 | 4.180 | 4.205 | 0.000 | 3742 | 8192 |
| `sdf_experiment` | 10 | 2.718 | 3.773 | 3.890 | 0.000 | 3682 | 6204 |

---

## 3. Track B — Schema-Driven Godot 4 Platform (Steps 1–3 Complete)

- **Why:** Unconstrained LLM code generation is brittle and bypasses low-end hardware budgets. Constraining AI to strict JSON forms compiled deterministically removes syntax errors, script injection, and unbudgeted assets.
- **Step 1 — Bounded JSON Schemas & Validator (`4eb96a9`):**
  - Created 4 Draft 2020-12 schemas (`create_entity`, `define_behavior`, `place_level_layout`, `define_dialogue`) with `schema_version: 1`, `additionalProperties: false`, closed enums, bounded numbers, and explicit `optimization` contracts (`lod_tier`, `collision_mode`, `shadow_caster`, `max_draw_distance_m`).
  - Built pure-stdlib [validator.py](file:///home/jai/Downloads/game%20engine/track_b/validator.py) enforcing structural rules **plus** cross-field invariants (FSM state existence, dialogue link integrity, grid bounds, duplicate tile rejection).
- **Steps 2–3 — Deterministic Compiler & Headless Verifier (`ead26ce`):**
  - Built [compiler.py](file:///home/jai/Downloads/game%20engine/track_b/compiler.py) emitting Godot 4 `format=3` `.tscn` scenes, static `*.data.json` bundles, and SHA-256 `manifest.json` with **zero generated scripts (`script_refs_emitted = 0`)**.
  - Built [godot_verify.gd](file:///home/jai/Downloads/game%20engine/track_b/godot_verify.gd) for headless Godot 4 verification (`scene_loads`, `null_refs`, `collision_errors`).
  - **Verified:** `7/7` tests in [test_validator.py](file:///home/jai/Downloads/game%20engine/track_b/test_validator.py) and [test_compiler.py](file:///home/jai/Downloads/game%20engine/track_b/test_compiler.py) pass in `0.006s`.

---

## 4. Security & Engineering Guarantees

1. **Memory Safety:** `unsafe_code = "deny"` across all 7 non-Vulkan Rust modules; `vulkan.rs` is the sole `unsafe` boundary, audited with `// SAFETY:` comments and `Drop` teardown.
2. **No Shell/Script Injection:** Python harness and `build.rs` use `shell=False` with allowlisted inputs; Track B compiler emits zero script code (`ExtResource` / `script =` forbidden).
3. **Zero Silent Failures:** Every benchmark row, Vulkan debug frame, and Track B schema validation fails loudly on `NaN`/`Inf`, timeouts, crashes, or validation errors.

---

## 5. Remaining Work & Next Milestones

1. **Install Godot 4.x** to run live `godot4 --headless --script track_b/godot_verify.gd` checks against compiled `.tscn` scenes.
2. **Track B Step 4:** Wire an AI API (provider-swappable, grammar-constrained JSON output) behind `track_b/validator.py` + `track_b/compiler.py`.
3. **Track B Steps 5–7 (Gated):** End-to-end playable demo → minimal cloud hosting (only after demo works) → fine-tuning on accumulated `(request → validated JSON)` logs.
