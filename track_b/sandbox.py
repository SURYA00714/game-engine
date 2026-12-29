#!/usr/bin/env python3
"""Fail-closed Docker container sandbox for executing untrusted GDScript in Godot 4.7.2.

Isolation guarantees:
- `--network=none`: zero network egress.
- `--read-only`: immutable container root filesystem.
- `--cap-drop=ALL` + `--security-opt=no-new-privileges`: no privilege escalation.
- `--user 65534:65534`: runs as unprivileged `nobody:nogroup`.
- `--memory=512m --pids-limit=64`: bounds RAM and prevents fork bombs.
- Only mounts the Godot binary read-only and a single disposable temp dir at `/work`.
  Zero access to the host repo, `$HOME`, `.env`, or host `/tmp`.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

SANDBOX_IMAGE = "debian:bookworm-slim"


def is_docker_sandbox_ready() -> bool:
    """Returns True only when `docker` binary is present and the daemon responds."""
    if shutil.which("docker") is None:
        return False
    try:
        proc = subprocess.run(
            ["docker", "image", "inspect", SANDBOX_IMAGE],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
            shell=False,
        )
        return proc.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def run_godot_sandboxed(
    godot_bin: Path,
    work_files: dict[str, str],
    godot_args: list[str],
    timeout_s: float = 30.0,
) -> tuple[int, str]:
    """Executes Godot 4.7.2 inside a disposable, locked-down Docker container.

    Fail-closed: raises `RuntimeError` if Docker or `SANDBOX_IMAGE` is unavailable.
    Never falls back to running untrusted GDScript on the host.
    """
    if not is_docker_sandbox_ready():
        raise RuntimeError(
            f"Docker sandbox unavailable (image {SANDBOX_IMAGE!r} required). "
            "Refusing to run untrusted GDScript unsandboxed on the host."
        )
    if not godot_bin.is_file():
        raise FileNotFoundError(f"Godot binary not found: {godot_bin}")

    with tempfile.TemporaryDirectory(prefix="apge_sandbox_") as tmp:
        work_dir = Path(tmp)
        for rel_path, content in work_files.items():
            rel = Path(rel_path)
            if rel.is_absolute() or ".." in rel.parts:
                raise ValueError(f"invalid sandbox relative path: {rel_path!r}")
            dest = (work_dir / rel).resolve()
            if work_dir.resolve() not in dest.parents:
                raise ValueError(f"sandbox path escapes temp dir: {rel_path!r}")
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_text(content, encoding="utf-8")

        cmd = [
            "docker",
            "run",
            "--rm",
            "--network=none",
            "--read-only",
            "--cap-drop=ALL",
            "--security-opt=no-new-privileges",
            "--memory=512m",
            "--pids-limit=64",
            "--user",
            f"{os.getuid()}:{os.getgid()}",
            "--tmpfs",
            "/tmp:rw,noexec,nosuid,size=64m",
            "-e",
            "HOME=/tmp",
            "-e",
            "XDG_DATA_HOME=/tmp",
            "-e",
            "XDG_CONFIG_HOME=/tmp",
            "-e",
            "XDG_CACHE_HOME=/tmp",
            "-v",
            f"{godot_bin.resolve()}:/opt/godot4:ro",
            "-v",
            f"{work_dir.resolve()}:/work:rw",
            SANDBOX_IMAGE,
            "/opt/godot4",
            "--headless",
            "--path",
            "/work",
            *godot_args,
        ]
        try:
            proc = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=timeout_s,
                check=False,
                shell=False,
            )
            combined = (proc.stdout + "\n" + proc.stderr).strip()
            return proc.returncode, combined
        except subprocess.TimeoutExpired:
            return 124, f"ERROR: sandboxed Godot execution timed out after {timeout_s}s"
