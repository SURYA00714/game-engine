#!/usr/bin/env python3
"""Crash-isolated, reproducible CSV benchmark harness for APGE (Phase 1).

Design rules:
- Each benchmark run executes in its own subprocess with shell=False.
- Case names and numeric bounds are strictly validated before execution.
- Every CSV row is flushed and fsynced immediately so crashes preserve prior rows.
- Failed, timed-out, or malformed runs are never recorded as status="ok".
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import math
import os
import platform
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

ALLOWED_CASE_RE = re.compile(r"^[a-z0-9_]{1,40}$")
ALLOWED_PROFILES = ("debug", "release")
CSV_FIELDS = [
    "timestamp_utc",
    "git_commit",
    "git_dirty",
    "build_profile",
    "os_kernel",
    "case",
    "run_index",
    "status",
    "exit_code",
    "wall_ms",
    "gpu_ms_avg",
    "rss_kb",
    "frames",
    "vertices",
    "triangles",
    "validation_errors",
    "device_name",
    "notes",
]

REPO_ROOT = Path(__file__).resolve().parent.parent


def _run_readonly(cmd: list[str], timeout_s: float = 5.0) -> str:
    try:
        proc = subprocess.run(
            cmd,
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=timeout_s,
            check=False,
            shell=False,
        )
        if proc.returncode != 0:
            return "unknown"
        return proc.stdout.strip() or "unknown"
    except (OSError, subprocess.TimeoutExpired):
        return "unknown"


def get_git_metadata() -> tuple[str, str]:
    commit = _run_readonly(["git", "rev-parse", "--short=12", "HEAD"])
    status = _run_readonly(["git", "status", "--porcelain"])
    if status == "unknown":
        dirty = "unknown"
    else:
        dirty = "true" if status else "false"
    return commit, dirty


def validate_case_name(case: str) -> str:
    if not ALLOWED_CASE_RE.fullmatch(case):
        raise ValueError(f"invalid benchmark case name: {case!r}")
    return case


def validate_metrics_json(raw_stdout: str, expected_case: str) -> dict[str, Any]:
    lines = [ln.strip() for ln in raw_stdout.splitlines() if ln.strip()]
    if len(lines) != 1:
        raise ValueError(f"expected exactly 1 JSON line on stdout, got {len(lines)}")
    payload = json.loads(lines[0])
    if not isinstance(payload, dict):
        raise ValueError("JSON output must be an object")

    required = {
        "case",
        "wall_ms",
        "gpu_ms_avg",
        "rss_kb",
        "frames",
        "vertices",
        "triangles",
        "validation_errors",
        "device_name",
    }
    missing = required - payload.keys()
    if missing:
        raise ValueError(f"missing JSON fields: {sorted(missing)}")

    if payload["case"] != expected_case:
        raise ValueError(
            f"case mismatch: expected {expected_case!r}, got {payload['case']!r}"
        )

    for float_field in ("wall_ms", "gpu_ms_avg"):
        val = payload[float_field]
        if isinstance(val, bool) or not isinstance(val, (int, float)):
            raise ValueError(f"{float_field} must be numeric")
        if not math.isfinite(val) or val < 0.0:
            raise ValueError(f"{float_field} out of range: {val!r}")

    for int_field in ("rss_kb", "frames", "vertices", "triangles", "validation_errors"):
        val = payload[int_field]
        if isinstance(val, bool) or not isinstance(val, int) or val < 0:
            raise ValueError(f"{int_field} must be a non-negative integer")

    if not isinstance(payload["device_name"], str) or not payload["device_name"]:
        raise ValueError("device_name must be a non-empty string")

    return payload


def run_single(
    binary: Path,
    case: str,
    run_index: int,
    duration_ms: int,
    timeout_s: float,
    build_profile: str,
    git_commit: str,
    git_dirty: str,
    os_kernel: str,
) -> dict[str, Any]:
    now = dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds")
    row: dict[str, Any] = {
        "timestamp_utc": now,
        "git_commit": git_commit,
        "git_dirty": git_dirty,
        "build_profile": build_profile,
        "os_kernel": os_kernel,
        "case": case,
        "run_index": run_index,
        "status": "error",
        "exit_code": "",
        "wall_ms": "",
        "gpu_ms_avg": "",
        "rss_kb": "",
        "frames": "",
        "vertices": "",
        "triangles": "",
        "validation_errors": "",
        "device_name": "",
        "notes": "",
    }

    cmd = [str(binary), "--case", case, "--duration-ms", str(duration_ms)]
    try:
        proc = subprocess.run(
            cmd,
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=timeout_s,
            check=False,
            shell=False,
        )
    except subprocess.TimeoutExpired:
        row["status"] = "timeout"
        row["notes"] = f"killed after {timeout_s}s"
        return row
    except OSError as exc:
        row["status"] = "spawn_error"
        row["notes"] = str(exc)[:200]
        return row

    row["exit_code"] = proc.returncode
    if proc.returncode != 0:
        row["status"] = "crash"
        err_text = (proc.stderr or "").strip().replace("\n", " | ")
        row["notes"] = err_text[:200]
        return row

    try:
        metrics = validate_metrics_json(proc.stdout, case)
    except (json.JSONDecodeError, ValueError) as exc:
        row["status"] = "invalid_output"
        row["notes"] = str(exc)[:200]
        return row

    row["status"] = "ok"
    row["wall_ms"] = f"{metrics['wall_ms']:.3f}"
    row["gpu_ms_avg"] = f"{metrics['gpu_ms_avg']:.3f}"
    row["rss_kb"] = metrics["rss_kb"]
    row["frames"] = metrics["frames"]
    row["vertices"] = metrics["vertices"]
    row["triangles"] = metrics["triangles"]
    row["validation_errors"] = metrics["validation_errors"]
    row["device_name"] = metrics["device_name"]
    return row


def resolve_binary(profile: str) -> Path:
    if profile not in ALLOWED_PROFILES:
        raise ValueError(f"unsupported profile: {profile!r}")
    binary = (REPO_ROOT / "target" / profile / "apge-bench").resolve()
    target_root = (REPO_ROOT / "target").resolve()
    if target_root not in binary.parents:
        raise ValueError("binary path escapes target directory")
    if not binary.is_file():
        raise FileNotFoundError(
            f"binary not found: {binary} (build with: cargo build{' --release' if profile == 'release' else ''})"
        )
    return binary


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run isolated APGE benchmarks to CSV.")
    parser.add_argument(
        "--cases",
        nargs="+",
        default=["null"],
        help="Allowlisted benchmark case names (default: null).",
    )
    parser.add_argument(
        "--repeats",
        type=int,
        default=3,
        help="Number of isolated runs per case (1..100).",
    )
    parser.add_argument(
        "--duration-ms",
        type=int,
        default=10,
        help="Duration parameter passed to the binary (0..5000).",
    )
    parser.add_argument(
        "--timeout-s",
        type=float,
        default=10.0,
        help="Per-run subprocess timeout in seconds (0.1..300).",
    )
    parser.add_argument(
        "--profile",
        choices=ALLOWED_PROFILES,
        default="release",
        help="Cargo build profile to execute.",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Output CSV path (defaults to benchmarks/results/<timestamp>.csv).",
    )
    args = parser.parse_args(argv)

    if not (1 <= args.repeats <= 100):
        parser.error("--repeats must be between 1 and 100")
    if not (0 <= args.duration_ms <= 5000):
        parser.error("--duration-ms must be between 0 and 5000")
    if not (0.1 <= args.timeout_s <= 300.0):
        parser.error("--timeout-s must be between 0.1 and 300")
    for case in args.cases:
        try:
            validate_case_name(case)
        except ValueError as exc:
            parser.error(str(exc))
    return args


def run_suite(
    cases: list[str],
    repeats: int,
    duration_ms: int,
    timeout_s: float,
    profile: str,
    output_path: Path,
) -> int:
    binary = resolve_binary(profile)
    git_commit, git_dirty = get_git_metadata()
    os_kernel = f"{platform.system()} {platform.release()}"

    output_path = output_path.resolve()
    output_path.parent.mkdir(parents=True, exist_ok=True)
    write_header = not output_path.exists() or output_path.stat().st_size == 0

    failures = 0
    with output_path.open("a", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=CSV_FIELDS)
        if write_header:
            writer.writeheader()
            fh.flush()
            os.fsync(fh.fileno())

        for case in cases:
            for run_index in range(repeats):
                row = run_single(
                    binary=binary,
                    case=case,
                    run_index=run_index,
                    duration_ms=duration_ms,
                    timeout_s=timeout_s,
                    build_profile=profile,
                    git_commit=git_commit,
                    git_dirty=git_dirty,
                    os_kernel=os_kernel,
                )
                writer.writerow(row)
                fh.flush()
                os.fsync(fh.fileno())
                if row["status"] != "ok":
                    failures += 1
                    print(
                        f"[{row['status']}] case={case} run={run_index} notes={row['notes']}",
                        file=sys.stderr,
                    )
                else:
                    print(
                        f"[ok] case={case} run={run_index} wall_ms={row['wall_ms']} gpu_ms={row['gpu_ms_avg']} rss_kb={row['rss_kb']} tris={row['triangles']} dev=\"{row['device_name']}\""
                    )
    return 1 if failures else 0


def main() -> int:
    args = parse_args()
    if args.output is None:
        stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        out = REPO_ROOT / "benchmarks" / "results" / f"phase1_{stamp}.csv"
    else:
        out = args.output
    return run_suite(
        cases=args.cases,
        repeats=args.repeats,
        duration_ms=args.duration_ms,
        timeout_s=args.timeout_s,
        profile=args.profile,
        output_path=out,
    )


if __name__ == "__main__":
    raise SystemExit(main())
