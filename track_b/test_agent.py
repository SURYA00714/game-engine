#!/usr/bin/env python3
"""Offline unit tests for track_b/agent.py planning and showcase helpers."""

from __future__ import annotations

import unittest

import agent
import validator as tv


class TestAgent(unittest.TestCase):
    def test_planner_routes_prompts_correctly(self) -> None:
        self.assertEqual(agent._decide_plan("create a circle", "auto"), ["create_entity"])
        self.assertEqual(
            agent._decide_plan("create a goblin guard", "auto"),
            ["define_behavior", "create_entity"],
        )
        self.assertEqual(
            agent._decide_plan("create a lava cave room with a guard", "auto"),
            ["define_behavior", "create_entity", "place_level_layout", "define_dialogue"],
        )
        self.assertEqual(agent._decide_plan("anything", "create_entity"), ["create_entity"])

    def test_showcase_level_passes_strict_schema(self) -> None:
        lvl = agent._build_showcase_level("prop_circle_01")
        tv.validate_document("place_level_layout", lvl)
        self.assertEqual(len(lvl["placements"]), 1)
        self.assertEqual(lvl["placements"][0]["entity_ref"], "prop_circle_01")


if __name__ == "__main__":
    unittest.main()
