#!/usr/bin/env bash
# Independent one-command reproduction script for APGE Track A (Phases 0-9).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "=== 1/6 Rust fmt, clippy, and unit tests ==="
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test

echo "=== 2/6 Release build ==="
cargo build --release

echo "=== 3/6 Python harness safety tests ==="
python3 -m unittest discover -s benchmarks -v

echo "=== 4/6 Debug Vulkan validation previews (0 errors required) ==="
cargo run -- --case cave_baseline --frames 5 --stats --save-preview benchmarks/results/cave_preview.ppm
cargo run -- --case sdf_experiment --stats --save-preview benchmarks/results/sdf_preview.ppm

echo "=== 5/6 Full isolated release benchmark suite (7 cases x 10 runs = 70 runs) ==="
python3 benchmarks/run_benchmark.py \
  --cases null cave_baseline chunk_edit physics_sync safety_stress sdf_experiment adaptive_policy \
  --repeats 10 \
  --profile release \
  --output benchmarks/results/track_a_full.csv

echo "=== 6/6 Summary table & SVG latency chart ==="
python3 benchmarks/analyze.py benchmarks/results/track_a_full.csv --svg docs/phase7_latency_chart.svg

echo "DONE: Track A reproduced cleanly."
