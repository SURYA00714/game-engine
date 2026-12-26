# APGE Track A — Publication-Quality Results Package (Phases 0–9)

A reproducible, low-end-hardware-first evaluation of procedural mesh vs. SDF geometry, localized spatial chunking, version-synced Rapier3D collision, hard safety budgets, and adaptive per-chunk representation selection.

## Environment

- **OS / Kernel:** Linux Mint 22.3 (`zena`), `7.0.0-30-generic` x86_64
- **CPU / RAM:** AMD Ryzen 3 7320U (4C/8T), `7.1 GiB` shared RAM
- **GPU / Driver:** AMD Radeon 610M (`RADV RAPHAEL_MENDOCINO`), Mesa `25.2.8`, Vulkan `1.4.318`
- **Toolchain:** `rustc 1.98.1`, `cargo 1.98.1`, `glslangValidator 11:15.1.0`, `VK_LAYER_KHRONOS_validation 1.3.275`, `Python 3.12.3`
- **Stack:** Rust + `ash 0.38` (isolated `unsafe` in `vulkan.rs` only) + plain GLSL 450→SPIR-V + `rapier3d 0.22`
- **Full audit:** [environment_report.txt](environment_report.txt)

## Phase-by-Phase Commit Log

| Phase | Deliverable | Commit | Key Result |
|---:|---|---|---|
| 0 | Hardware/driver/Vulkan audit & repo setup | `4da57ec` | `RADV` Vulkan 1.4.318, validation layer & `glslangValidator` verified |
| 1 | Strict Rust workspace & crash-isolated CSV harness | `7e95a69` | `unsafe_code=deny`, `shell=False`, fsynced CSV, crash/timeout tests pass |
| 2 | Headless Vulkan cave baseline + preview | `a91ce04` | `0.506 ms` CPU / `0.336 ms` GPU, `val_errors=0`, `cave_preview.ppm` |
| 3 | Fixed-size chunking, state machine & edits | `06adc9a` | Center/face/edge/corner tests (`1/2/4/8`), `11.0×` speedup vs full rebuild |
| 4 | Rapier3D version-synced chunk collision | `aae168e` | `0.110 ms` single-chunk collider sync, post-carve raycast verified |
| 5 | Hard memory/queue budgets & recovery | `95f0408` | Queue flood shed `184/200` edits cleanly, `3.8 MiB` RSS under ceiling |
| 6 | Small SDF carve + Marching Tetrahedra | `5cfdbbe` | `eval_ms=0.278` vs `extract_ms=2.513` (90% extraction), `sdf_preview.ppm` |
| 7 | Mesh vs. SDF comparison report (60 runs) | `cca292f` | [phase7_comparison_report.md](phase7_comparison_report.md) — GO for narrow Phase 8 |
| 8 | Adaptive Mesh+SDF per-chunk policy | `ce3b0ec` | **`5.26×` faster** & **`69.0%` fewer tris** vs all-SDF on 16-chunk mix |
| 9 | Independent rerun script & results package | *this commit* | `benchmarks/reproduce_all.sh` (70 isolated runs + validation previews) |

## Visual Artifacts

- **Phase 7 latency chart:** [phase7_latency_chart.svg](phase7_latency_chart.svg)
- **Phase 8 adaptive chart:** [phase8_adaptive_chart.svg](phase8_adaptive_chart.svg)
- **Rendered Vulkan previews** *(regenerated locally by `benchmarks/reproduce_all.sh`, gitignored)*:
  - `benchmarks/results/cave_preview.ppm` (`1280×720`, rocky cave tunnel, `0` validation errors)
  - `benchmarks/results/sdf_preview.ppm` (`1280×720`, carved SDF block, `0` validation errors)

## Security & Quality Bar

- Workspace lints deny `unsafe_code`, `clippy::all`, `unwrap_used`, `expect_used`, and `panic` across all safe modules (`main.rs`, `cave.rs`, `chunk.rs`, `physics.rs`, `safety.rs`, `sdf.rs`, `adaptive.rs`).
- Only `crates/apge-bench/src/vulkan.rs` allows `unsafe`, with `// SAFETY:` invariants on every block and `VK_LAYER_KHRONOS_validation` enforced in debug builds (`0` errors, `0` warnings).
- Python harness uses `shell=False`, allowlisted case names, bounded numeric arguments, strict JSON validation (rejects `NaN`/`Inf`/missing fields), timeouts, and `flush()` + `os.fsync()` per CSV row.

## Explicit Caveats & Limitations

- Single hardware target (`Ryzen 3 7320U` + `Radeon 610M`); discrete GPUs and larger worlds will shift ratios.
- Headless offscreen rendering excludes window/swapchain presentation jitter.
- Phase 6 SDF uses unindexed CPU Marching Tetrahedra; indexed Surface Nets or GPU compute extraction would reduce both `extract_ms` and triangle count.
- Dynamic GPU buffer re-upload for edited chunks is not yet measured in end-to-end frame time.

## Independent One-Command Reproduction

```bash
chmod +x benchmarks/reproduce_all.sh
./benchmarks/reproduce_all.sh
```
