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

DEFAULT_MODEL = "gemini-2.5-flash"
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
        out["enum"] = list(node["enum"])
    elif "const" in node:
        out["enum"] = [node["const"]]
        out.setdefault("type", "INTEGER" if isinstance(node["const"], int) else "STRING")
    if "properties" in node and isinstance(node["properties"], dict):
        out["properties"] = {k: _to_gemini_schema(v) for k, v in node["properties"].items()}
    if "required" in node:
        out["required"] = list(node["required"])
    if "items" in node and isinstance(node["items"], dict):
        out["items"] = _to_gemini_schema(node["items"])
    if "minimum" in node:
        out["minimum"] = node["minimum"]
    if "maximum" in node:
        out["maximum"] = node["maximum"]
    if "minItems" in node:
        out["minItems"] = node["minItems"]
    if "maxItems" in node:
        out["maxItems"] = node["maxItems"]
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


def generate_validated(
    schema_name: str,
    prompt: str,
    model: str = DEFAULT_MODEL,
    timeout_s: float = 30.0,
) -> dict[str, Any]:
    """Calls Gemini API using `GEMINI_API_KEY` from env or `.env` and returns validated JSON."""
    api_key = _load_env_key("GEMINI_API_KEY")
    if not api_key:
        raise RuntimeError(
            "GEMINI_API_KEY is not set in environment or .env. "
            "Paste it after GEMINI_API_KEY= in .env (never commit or paste in chat)."
        )
    if not model.replace("-", "").replace(".", "").isalnum():
        raise ValueError(f"invalid model identifier: {model!r}")

    body = json.dumps(build_request_body(schema_name, prompt)).encode("utf-8")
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
    try:
        with urllib.request.urlopen(req, timeout=timeout_s) as resp:
            raw_json = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        # Never echo request headers or API key.
        raise RuntimeError(f"Gemini API HTTP error: {exc.code}") from None
    except urllib.error.URLError as exc:
        raise RuntimeError(f"Gemini API network error: {exc.reason}") from None

    return extract_and_validate(schema_name, raw_json)


def log_validated_pair(log_path: Path, schema_name: str, prompt: str, validated: dict[str, Any]) -> None:
    """Appends a clean (prompt -> validated JSON) record for future fine-tuning data."""
    log_path.parent.mkdir(parents=True, exist_ok=True)
    record = {"schema": schema_name, "prompt": prompt, "output": validated}
    with log_path.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, sort_keys=True) + "\n")
