# Phase 7 — Mesh vs. SDF Comparison Report

- **Commit:** `5cfdbbec2509` (`git_dirty=false`, `release` profile)
- **Hardware:** AMD Ryzen 3 7320U (4C/8T), Radeon 610M (RADV, Mesa `25.2.8`, Vulkan `1.4.318`), `7.1 GiB` shared RAM
- **Protocol:** `6` cases × `10` isolated subprocess runs = **`60` runs**, `0` failures/timeouts (`skipped_non_ok=0`)
- **Chart:** [phase7_latency_chart.svg](phase7_latency_chart.svg)

## Measured Summary (Release)

| Case | n | Median ms | p95 ms | p99 ms | Min ms | Max ms | GPU ms | RSS KiB | Tris | Device |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `cave_baseline` | 10 | 0.506 | 0.615 | 0.657 | 0.483 | 0.668 | 0.336 | 56192 | 9120 | AMD Radeon 610M (RADV RAPHAEL_MENDOCINO) |
| `chunk_edit` | 10 | 0.049 | 0.084 | 0.094 | 0.046 | 0.096 | 0.000 | 3802 | 7680 | cpu-chunk-grid |
| `null` | 10 | 10.070 | 10.079 | 10.080 | 10.064 | 10.080 | 0.000 | 2614 | 0 | none |
| `physics_sync` | 10 | 0.110 | 0.135 | 0.137 | 0.085 | 0.137 | 0.000 | 8320 | 512 | rapier3d-trimesh |
| `safety_stress` | 10 | 4.614 | 5.551 | 5.730 | 4.210 | 5.775 | 0.000 | 3812 | 8192 | budget-guard |
| `sdf_experiment` | 10 | 2.930 | 3.164 | 3.166 | 2.827 | 3.167 | 0.000 | 3686 | 6204 | cpu-sdf-mt |

## Honest Findings — Where Each Representation Wins and Loses

1. **Edit Latency — Mesh Chunking Wins Decisively (`~60x` faster):**
   - `chunk_edit` median: **`0.049 ms`** per localized edit (`p95 = 0.084 ms`).
   - `sdf_experiment` median: **`2.930 ms`** per chunk (`p95 = 3.164 ms`).
   - Breakdown from Phase 6 shows **~90%** of SDF cost is CPU mesh extraction + gradient normals (`extract_ms ≈ 2.51 ms`), not field evaluation (`eval_ms ≈ 0.28 ms`).
2. **Triangle Efficiency — Mesh Chunking Wins (`12x` fewer triangles):**
   - One heightfield chunk produces **`512` tris / `289` verts**.
   - One carved SDF chunk (`24³`) produces **`6,204` tris / `18,612` unindexed verts**.
3. **Physics Sync — Version-Gated Rapier3D Is Cheap:**
   - Rebuilding a single modified chunk collider takes **`0.110 ms` median** (`p95 = 0.135 ms`), vs. `~5.05 ms` initial 64-collider build (`~46x` reduction).
4. **Topological Freedom — SDF Wins:**
   - Procedural heightfield chunks cannot represent true overhangs, arches, or spherical caves inside a chunk. SDF handles arbitrary boolean carving cleanly and renders cleanly on Radeon 610M (`0.178 ms` GPU, `0` validation errors).
5. **Memory Safety — Bounded Under Stress:**
   - Flooding 200 edits under `max_queue_depth=16` shed `184` excess edits cleanly and capped peak RSS at **`3,812 KiB`** (well below the `256 MiB` test ceiling).
6. **GPU Headroom:**
   - Both `cave_baseline` (`0.336 ms` GPU) and carved SDF preview (`0.178 ms` GPU) fit comfortably inside a `16.67 ms` (60 Hz) frame budget at `1280×720`.

## Caveats (What Does NOT Generalize Yet)

- CPU timings exclude GPU vertex-buffer re-upload for edited chunks.
- `sdf_experiment` uses unindexed **Marching Tetrahedra** on the CPU; vertex deduplication (Surface Nets / indexed Marching Cubes) or GPU compute extraction would cut both triangle count and `extract_ms` materially.
- Benchmarks ran on one integrated GPU (`Radeon 610M`); discrete GPUs and different scene scales will shift CPU/GPU ratios.
- No window/swapchain presentation jitter is included in headless timing.

## Phase 8 Decision — Adaptive Per-Chunk Policy: **GO (Narrow Scope)**

The data **justifies** a minimal, evidence-based adaptive policy in **Phase 8**:
- Default every uncarved or shallowly displaced chunk to the **fast heightfield mesh representation** (`0.049 ms`, `512` tris).
- Promote **only** chunks flagged with volumetric/overhang edits to **SDF extraction** (`2.930 ms`, `6,204` tris), bounded by Phase 5's `BudgetPolicy`.
- **Expected outcome:** retain SDF topological flexibility for actively carved cave pockets while keeping overall rebuild cost close to the pure mesh baseline on mixed workloads.

## Reproduce

```bash
cargo build --release
python3 benchmarks/run_benchmark.py \
  --cases null cave_baseline chunk_edit physics_sync safety_stress sdf_experiment \
  --repeats 10 --profile release --output benchmarks/results/phase7_suite.csv
python3 benchmarks/analyze.py benchmarks/results/phase7_suite.csv --svg docs/phase7_latency_chart.svg
```
