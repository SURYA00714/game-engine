#!/usr/bin/env python3
"""Unit & integration tests for benchmarks/run_benchmark.py."""

from __future__ import annotations

import csv
import tempfile
import unittest
from pathlib import Path

import run_benchmark as rb


class TestHarnessValidation(unittest.TestCase):
    def test_case_name_allowlist(self) -> None:
        self.assertEqual(rb.validate_case_name("null"), "null")
        self.assertEqual(rb.validate_case_name("self_crash"), "self_crash")
        for bad in ("", "null;ls", "../bad", "UPPER", "a" * 41):
            with self.assertRaises(ValueError):
                rb.validate_case_name(bad)

    def test_metrics_validation_rejects_bad_payloads(self) -> None:
        bad_outputs = [
            "",
            "not json",
            '{"case":"null","wall_ms":NaN,"rss_kb":1,"frames":0}',
            '{"case":"null","wall_ms":-1.0,"rss_kb":1,"frames":0}',
            '{"case":"other","wall_ms":1.0,"rss_kb":1,"frames":0}',
            '{"case":"null","wall_ms":1.0,"rss_kb":true,"frames":0}',
            '{"case":"null","wall_ms":1.0,"rss_kb":1,"frames":0}\nextra',
        ]
        for raw in bad_outputs:
            with self.assertRaises((ValueError, Exception)):
                rb.validate_metrics_json(raw, "null")


class TestHarnessExecution(unittest.TestCase):
    def test_null_crash_and_timeout_preserve_csv(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out_csv = Path(tmp) / "suite.csv"
            exit_code = rb.run_suite(
                cases=["null", "self_crash", "self_timeout"],
                repeats=1,
                duration_ms=5,
                timeout_s=0.4,
                profile="release",
                output_path=out_csv,
            )
            self.assertEqual(exit_code, 1)
            with out_csv.open("r", encoding="utf-8", newline="") as fh:
                rows = list(csv.DictReader(fh))

        self.assertEqual(len(rows), 3)
        by_case = {r["case"]: r for r in rows}
        self.assertEqual(by_case["null"]["status"], "ok")
        self.assertGreater(float(by_case["null"]["wall_ms"]), 0.0)
        self.assertEqual(by_case["self_crash"]["status"], "crash")
        self.assertEqual(by_case["self_timeout"]["status"], "timeout")
        # Never record metrics on failed/timed-out rows.
        self.assertEqual(by_case["self_crash"]["wall_ms"], "")
        self.assertEqual(by_case["self_timeout"]["wall_ms"], "")


if __name__ == "__main__":
    unittest.main()
