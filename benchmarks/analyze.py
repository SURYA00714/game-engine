#!/usr/bin/env python3
"""Pure-stdlib CSV analyzer and SVG chart generator for APGE Phase 7.

Computes median, p95, p99, min, max for every benchmark case with status="ok"
and rejects incomplete/failed rows from summary statistics.
"""

from __future__ import annotations

import argparse
import csv
import html
import math
import statistics
from collections import defaultdict
from pathlib import Path


def percentile(sorted_vals: list[float], p: float) -> float:
    if not sorted_vals:
        return 0.0
    if len(sorted_vals) == 1:
        return sorted_vals[0]
    rank = (len(sorted_vals) - 1) * (p / 100.0)
    lo = math.floor(rank)
    hi = math.ceil(rank)
    if lo == hi:
        return sorted_vals[lo]
    frac = rank - lo
    return sorted_vals[lo] * (1.0 - frac) + sorted_vals[hi] * frac


def summarize(csv_path: Path) -> tuple[list[dict[str, object]], int, str]:
    by_case: dict[str, list[dict[str, str]]] = defaultdict(list)
    skipped = 0
    commit = "unknown"

    with csv_path.open("r", encoding="utf-8", newline="") as fh:
        for row in csv.DictReader(fh):
            if commit == "unknown" and row.get("git_commit"):
                commit = row["git_commit"]
            if row.get("status") != "ok":
                skipped += 1
                continue
            by_case[row["case"]].append(row)

    summary: list[dict[str, object]] = []
    for case in sorted(by_case.keys()):
        rows = by_case[case]
        walls = sorted(float(r["wall_ms"]) for r in rows)
        gpus = sorted(float(r["gpu_ms_avg"]) for r in rows)
        rss = sorted(int(r["rss_kb"]) for r in rows)
        tris = int(rows[-1]["triangles"])
        verts = int(rows[-1]["vertices"])
        summary.append(
            {
                "case": case,
                "n": len(rows),
                "median_ms": statistics.median(walls),
                "p95_ms": percentile(walls, 95.0),
                "p99_ms": percentile(walls, 99.0),
                "min_ms": walls[0],
                "max_ms": walls[-1],
                "gpu_median_ms": statistics.median(gpus),
                "rss_median_kb": int(statistics.median(rss)),
                "verts": verts,
                "tris": tris,
                "device": rows[-1]["device_name"],
            }
        )
    return summary, skipped, commit


def format_markdown_table(summary: list[dict[str, object]]) -> str:
    lines = [
        "| Case | n | Median ms | p95 ms | p99 ms | Min ms | Max ms | GPU ms | RSS KiB | Tris | Device |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|",
    ]
    for s in summary:
        lines.append(
            f"| `{s['case']}` | {s['n']} | {s['median_ms']:.3f} | {s['p95_ms']:.3f} | "
            f"{s['p99_ms']:.3f} | {s['min_ms']:.3f} | {s['max_ms']:.3f} | "
            f"{s['gpu_median_ms']:.3f} | {s['rss_median_kb']} | {s['tris']} | {s['device']} |"
        )
    return "\n".join(lines)


def write_svg_chart(summary: list[dict[str, object]], out_svg: Path) -> None:
    filtered = [s for s in summary if s["case"] != "null"]
    if not filtered:
        return
    width = 760
    bar_h = 28
    gap = 18
    top = 56
    left = 155
    right = 120
    plot_w = width - left - right
    height = top + len(filtered) * (bar_h + gap) + 46
    max_val = max(float(s["p95_ms"]) for s in filtered) or 1.0

    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" font-family="ui-monospace, SFMono-Regular, monospace">',
        f'<rect width="{width}" height="{height}" fill="#0f141b" rx="8"/>',
        '<text x="24" y="32" fill="#e6edf3" font-size="15" font-weight="bold">'
        'APGE Phase 7 — Wall Latency Comparison (Median vs p95, ms, lower is faster)</text>',
    ]

    for i, s in enumerate(filtered):
        y = top + i * (bar_h + gap)
        med = float(s["median_ms"])
        p95 = float(s["p95_ms"])
        med_w = max(2.0, (med / max_val) * plot_w)
        p95_w = max(2.0, (p95 / max_val) * plot_w)
        label = html.escape(str(s["case"]))

        parts.append(
            f'<text x="{left - 12}" y="{y + 19}" fill="#c9d1d9" font-size="12" '
            f'text-anchor="end">{label}</text>'
        )
        parts.append(
            f'<rect x="{left}" y="{y}" width="{plot_w}" height="{bar_h}" fill="#1c2430" rx="4"/>'
        )
        parts.append(
            f'<rect x="{left}" y="{y + 4}" width="{p95_w:.1f}" height="{bar_h - 8}" '
            f'fill="#3b82f6" fill-opacity="0.45" rx="3"/>'
        )
        parts.append(
            f'<rect x="{left}" y="{y + 4}" width="{med_w:.1f}" height="{bar_h - 8}" '
            f'fill="#22c55e" rx="3"/>'
        )
        parts.append(
            f'<text x="{left + plot_w + 10}" y="{y + 19}" fill="#e6edf3" font-size="11">'
            f'{med:.3f} / {p95:.3f}</text>'
        )

    ly = height - 18
    parts.extend(
        [
            f'<rect x="{left}" y="{ly - 9}" width="12" height="10" fill="#22c55e" rx="2"/>',
            f'<text x="{left + 18}" y="{ly}" fill="#8b949e" font-size="11">Median (ms)</text>',
            f'<rect x="{left + 115}" y="{ly - 9}" width="12" height="10" fill="#3b82f6" fill-opacity="0.65" rx="2"/>',
            f'<text x="{left + 133}" y="{ly}" fill="#8b949e" font-size="11">p95 (ms)</text>',
            "</svg>",
        ]
    )

    out_svg.parent.mkdir(parents=True, exist_ok=True)
    out_svg.write_text("\n".join(parts) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Analyze APGE benchmark CSV.")
    parser.add_argument("csv_path", type=Path, help="Input CSV file.")
    parser.add_argument("--svg", type=Path, default=None, help="Optional SVG chart output.")
    args = parser.parse_args()

    summary, skipped, commit = summarize(args.csv_path)
    print(f"<!-- commit={commit} skipped_non_ok={skipped} -->")
    print(format_markdown_table(summary))
    if args.svg is not None:
        write_svg_chart(summary, args.svg)
        print(f"wrote svg: {args.svg}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
