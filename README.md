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
  apge-bench/              # Phase 1 benchmark runner binary (std-only)
benchmarks/
  run_benchmark.py         # Crash-isolated, fsynced CSV benchmark harness
  test_harness.py          # Unit & integration tests for harness safety
  results/                 # Generated CSV outputs (gitignored)
docs/
  environment_report.txt   # Phase 0 hardware, driver, and toolchain audit
  planning/                # Dated planning PDFs (chronological)
```

## Phase Tracker (Track A)

- [x] **Phase 0:** Environment audit (`vulkaninfo`, `VK_LAYER_KHRONOS_validation`, `glslangValidator`, `rustc`, `environment_report.txt`)
- [x] **Phase 1:** Benchmark harness (Rust workspace + Python crash-isolated CSV runner + null/crash/timeout tests)
- [ ] **Phase 2:** Deterministic mesh cave baseline (Vulkan + validation layers + timestamps + RSS)
- [ ] **Phase 3:** Fixed-size chunking & localized edits
- [ ] **Phase 4:** Rapier3D collision integration
- [ ] **Phase 5:** Memory/safety budgets & failure recovery
- [ ] **Phase 6:** Small SDF carve-and-extract experiment
- [ ] **Phase 7:** Mesh vs. SDF comparison report
- [ ] **Phase 8:** Adaptive per-chunk policy (only if justified)
- [ ] **Phase 9:** Publication-quality results package
