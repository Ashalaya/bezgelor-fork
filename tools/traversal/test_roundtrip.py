"""Validate the recorded walk against the outbound plan before checking geometry."""

import json
import math
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock

from roundtrip import check_roundtrip
from walk import Result


WEST = [[0, -147.93, -304], [0, -152.12, -215], [-30, -151.77, -172],
        [-30, -147.68, -95], [0, -147.69, -50], [0, -143.93, 0]]
EAST = [[-x, y, z] for x, y, z in WEST]
PLAN = {"world_id": 2173, "build": 16042, "command": "crossing", "status": "clear",
        "route": "west", "waypoints": WEST}


def replay(path):
    """One point at each turn, including the pad shared by both walks."""
    points = [path[0]]
    for a, b in zip(path, path[1:]):
        count = math.ceil(math.dist(a, b) / 1.2)
        for i in range(1, count):
            points.append([u + (v - u) * i / count for u, v in zip(a, b)])
        points.append(b)
    return points + points[-2::-1]


class RoundtripTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name, "crossing.json")
        self.path.write_text(json.dumps(PLAN), encoding="utf-8")
        self.scene = Mock()

    def test_complete_replay_preserves_geometry_verdict(self):
        for side, path in (("west", WEST), ("east", EAST)):
            self.path.write_text(json.dumps(PLAN | {"route": side, "waypoints": path}), encoding="utf-8")
            points = replay(path)
            for status in ("clear", "unknown", "blocked"):
                with self.subTest(side=side, status=status):
                    self.scene.check.return_value = Result(status, "test verdict", 0, tuple(points[0]))
                    row = check_roundtrip(self.scene, self.path, points)
                    self.assertEqual(self.scene.check.call_args.args[0], points)
                    self.assertEqual((row["route"], row["positions_sent"]), (side, len(points) - 1))
                    self.assertEqual((row["status"], row["matched"]), (status, status == "clear"))
                    self.assertEqual(row["reason"], "test verdict")

    def test_bad_replays_cannot_claim_a_clear_geometry_result(self):
        points = replay(WEST)
        a, b = points[:2]
        backwards = [[u + (v - u) * f for u, v in zip(a, b)] for f in (0.6, 0.4)]
        cases = {
            "wrong ramp": replay(EAST),
            "missing return": points[:len(points) // 2 + 1],
            "missing last position": points[:-1],
            "reversed plan": replay(WEST[::-1]),
            "skipped corner": replay(WEST[:2] + WEST[3:]),
            "duplicate": [a] + points,
            "backtracking": [a] + backwards + points[1:],
            "long step": [a] + points[2:],
        }
        for name, bad in cases.items():
            with self.subTest(name=name), self.assertRaises(ValueError):
                check_roundtrip(self.scene, self.path, bad)
        self.scene.check.assert_not_called()

    def test_invalid_plan_cannot_certify_a_replay(self):
        points = replay(WEST)
        for change in ({"world_id": 22}, {"build": 1}, {"command": "pilot"}, {"status": "blocked"},
                       {"route": "center"}, {"waypoints": []}, {"waypoints": WEST[::-1]}):
            self.path.write_text(json.dumps(PLAN | change), encoding="utf-8")
            with self.subTest(change=change), self.assertRaises(ValueError):
                check_roundtrip(self.scene, self.path, points)
        self.scene.check.assert_not_called()
