#!/usr/bin/env python3
"""Provider-swappable Gemini API client for Track B Step 4 (pure stdlib).

Security invariants:
- Reads `GEMINI_API_KEY` strictly from the environment (never hardcoded, logged, or committed).
- Uses HTTPS `responseMimeType="application/json"` + `responseSchema` for constrained output.
- Every AI response is re-validated through `track_b/validator.py` before being accepted.
"""

from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

import validator as tv

DEFAULT_MODEL = "gemini-3.5-flash-lite"
FALLBACK_MODELS = (
    "gemini-3.5-flash-lite",
    "gemini-3-flash-preview",
    "gemini-flash-lite-latest",
    "gemini-3.1-flash-lite",
)
API_BASE = "https://generativelanguage.googleapis.com/v1beta/models"


def _to_gemini_schema(node: dict[str, Any]) -> dict[str, Any]:
    """Converts a Draft 2020-12 schema subset into Gemini's OpenAPI-style `responseSchema`."""
    out: dict[str, Any] = {}
    if "type" in node:
        t = node["type"]
        if isinstance(t, list):
            non_null = [x for x in t if x != "null"]
            out["type"] = non_null[0].upper() if non_null else "STRING"
            if "null" in t:
                out["nullable"] = True
        else:
            out["type"] = t.upper()
    if "enum" in node:
        out["enum"] = [str(x) for x in node["enum"]]
    elif "const" in node:
        c = node["const"]
        if isinstance(c, bool):
            out["type"] = "BOOLEAN"
        elif isinstance(c, int):
            out["type"] = "INTEGER"
            out["minimum"] = c
            out["maximum"] = c
        elif isinstance(c, float):
            out["type"] = "NUMBER"
            out["minimum"] = c
            out["maximum"] = c
        else:
            out["type"] = "STRING"
            out["enum"] = [str(c)]
    if "properties" in node and isinstance(node["properties"], dict):
        out["properties"] = {k: _to_gemini_schema(v) for k, v in node["properties"].items()}
    if "required" in node:
        out["required"] = list(node["required"])
    if "items" in node and isinstance(node["items"], dict):
        out["items"] = _to_gemini_schema(node["items"])
    # Note: Numeric/array bounds (minimum/maximum/minItems/maxItems) and regex patterns
    # are intentionally enforced locally by `track_b/validator.py` so Gemini's server-side
    # constrained-decoding grammar stays compact and fast.
    return out


def build_request_body(schema_name: str, prompt: str) -> dict[str, Any]:
    """Builds the constrained-decoding JSON payload for a single schema endpoint."""
    raw_schema = tv._load_schema(schema_name)
    gemini_schema = _to_gemini_schema(raw_schema)
    return {
        "contents": [
            {
                "role": "user",
                "parts": [
                    {
                        "text": (
                            f"Fill the `{schema_name}` JSON form strictly according to the schema "
                            "for this request. Output only valid schema data.\n\n"
                            f"Request: {prompt}"
                        )
                    }
                ],
            }
        ],
        "generationConfig": {
            "temperature": 0.1,
            "responseMimeType": "application/json",
            "responseSchema": gemini_schema,
        },
    }


def extract_and_validate(schema_name: str, api_response: dict[str, Any]) -> dict[str, Any]:
    """Extracts generated JSON text from a Gemini response and validates all invariants."""
    try:
        text = api_response["candidates"][0]["content"]["parts"][0]["text"]
    except (KeyError, IndexError, TypeError) as exc:
        raise tv.ValidationError("malformed Gemini response envelope") from exc
    if not isinstance(text, str) or not text.strip():
        raise tv.ValidationError("empty Gemini response text")
    data = json.loads(text)
    return tv.validate_document(schema_name, data)


def _load_env_key(env_name: str = "GEMINI_API_KEY") -> str:
    val = os.environ.get(env_name, "").strip()
    if val:
        return val
    env_file = Path(__file__).resolve().parent.parent / ".env"
    if env_file.is_file():
        for raw in env_file.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            if k.strip() == env_name:
                return v.strip().strip('"').strip("'")
    return ""


def _call_model(
    model: str, api_key: str, body: bytes, timeout_s: float
) -> dict[str, Any]:
    url = f"{API_BASE}/{model}:generateContent"
    req = urllib.request.Request(
        url=url,
        data=body,
        headers={
            "Content-Type": "application/json",
            "x-goog-api-key": api_key,
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout_s) as resp:
        return json.loads(resp.read().decode("utf-8"))


def generate_validated(
    schema_name: str,
    prompt: str,
    model: str = DEFAULT_MODEL,
    timeout_s: float = 20.0,
    max_retries: int = 2,
) -> dict[str, Any]:
    """Calls Gemini API using `GEMINI_API_KEY` from env or `.env` and returns validated JSON.

    Automatically falls back across `FALLBACK_MODELS` on timeout/transient 429/5xx, and
    feeds local `ValidationError` messages back to the model up to `max_retries` times.
    """
    api_key = _load_env_key("GEMINI_API_KEY")
    if not api_key:
        raise RuntimeError(
            "GEMINI_API_KEY is not set in environment or .env. "
            "Paste it after GEMINI_API_KEY= in .env (never commit or paste in chat)."
        )
    if not model.replace("-", "").replace(".", "").isalnum():
        raise ValueError(f"invalid model identifier: {model!r}")

    candidates: list[str] = [model]
    for m in FALLBACK_MODELS:
        if m not in candidates:
            candidates.append(m)

    current_prompt = prompt
    last_error: Exception | None = None

    for _attempt in range(max_retries + 1):
        body = json.dumps(build_request_body(schema_name, current_prompt)).encode("utf-8")
        raw_json: dict[str, Any] | None = None
        net_error: str = ""

        for cand_model in candidates:
            try:
                raw_json = _call_model(cand_model, api_key, body, timeout_s)
                break
            except urllib.error.HTTPError as exc:
                detail = ""
                try:
                    err_body = json.loads(exc.read().decode("utf-8"))
                    detail = str(err_body.get("error", {}).get("message", ""))[:180]
                except Exception:
                    detail = ""
                net_error = f"HTTP {exc.code} ({cand_model}): {detail}"
                if exc.code in (429, 500, 502, 503, 504):
                    continue
                raise RuntimeError(f"Gemini API {net_error}") from None
            except (urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError) as exc:
                net_error = f"{type(exc).__name__} ({cand_model}): {exc}"
                continue

        if raw_json is None:
            raise RuntimeError(f"Gemini API unavailable: {net_error}")

        try:
            return extract_and_validate(schema_name, raw_json)
        except tv.ValidationError as exc:
            last_error = exc
            current_prompt = (
                f"{prompt}\n\n"
                f"Previous output was rejected by validator with: {exc}. "
                "Fix ONLY that violation and keep all values within schema bounds."
            )

    assert last_error is not None
    raise last_error


def search_godot_reference(topic: str, timeout_s: float = 12.0) -> str:
    """Queries Gemini with Google Search grounding for concise Godot 4.x reference patterns.

    Returns a short text brief, or `""` if offline / unsupported / quota-limited.
    """
    api_key = _load_env_key("GEMINI_API_KEY")
    if not api_key:
        return ""
    payload: dict[str, Any] = {
        "contents": [
            {
                "role": "user",
                "parts": [
                    {
                        "text": (
                            "Give a concise 6-bullet technical reference for Godot 4.x GDScript "
                            f"(camera rig, physics, level layout, and visual polish) for: {topic[:240]}"
                        )
                    }
                ],
            }
        ],
        "tools": [{"google_search": {}}],
        "generationConfig": {"temperature": 0.1, "maxOutputTokens": 512},
    }
    body = json.dumps(payload).encode("utf-8")
    for cand in FALLBACK_MODELS:
        try:
            resp = _call_model(cand, api_key, body, timeout_s)
            parts = resp["candidates"][0]["content"]["parts"]
            text = "\n".join(p.get("text", "") for p in parts if "text" in p).strip()
            if text:
                return text[:1600]
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError, KeyError, IndexError):
            continue
    return ""


def log_validated_pair(log_path: Path, schema_name: str, prompt: str, validated: dict[str, Any]) -> None:
    """Appends a clean (prompt -> validated JSON) record for future fine-tuning data."""
    log_path.parent.mkdir(parents=True, exist_ok=True)
    record = {"schema": schema_name, "prompt": prompt, "output": validated}
    with log_path.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, sort_keys=True) + "\n")
