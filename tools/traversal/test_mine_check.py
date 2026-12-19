"""Compare both Bot Kit crossing directions against the observed door sequence."""

import json
import math
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from door_check import IDENTITY, STANDING_POINTS
from mine import CHAMBER_SIDE, MINE_SIDE
from test_check_walk import CLIENT_INDEX, run_cli
from walk import Result


TRACE = IDENTITY | {"stand_states": [3, 4, 3], "positions": STANDING_POINTS}
HIT = Result("blocked", "body", 9, (3929, -1045, -3847), 884629)
UNKNOWN = Result("unknown", "no walkable surface", 1, MINE_SIDE)


def scene(walk=None, start=None):
    def check(points):
        result = start if points[0] == points[-1] else walk
        return result or Result("clear", "static geometry", len(points) - 2, points[-1])

    return Mock(check=check)


class MineCheckTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.file = Path(tmp.name) / "door.json"
        self.file.write_text(json.dumps(TRACE), encoding="utf-8")

    def check(self, code, status, index="dummy.index"):
        with patch("asyncio.sleep"), patch("check_walk.load", side_effect=AssertionError("unexpected lab load")):
            actual, report = run_cli("mine", str(self.file), index=index)
        self.assertEqual((actual, report["status"]), (code, status), report)
        self.assertFalse(report["client_confirmed"])
        self.assertFalse(report["traversal_verified"])
        self.assertEqual(report["world_id"], 51)
        return report.get("checks", [])

    def assert_crossings(self, rows):
        self.assertEqual(len(rows), 6)
        for row, state, direction in zip(rows, (3, 3, 4, 4, 3, 3), ("to_chamber", "to_mine") * 3):
            self.assertEqual((row["stand_state"], row["mesh"], row["direction"]), (state, state - 3, direction))
            self.assertTrue(row["matched"])
            self.assertGreater(row["positions_sent"], 2)
            self.assertEqual(len(row["position"]), 3)
            if state == 3:
                self.assertEqual((row["status"], row["reason"], row["source"]), ("blocked", "body", 884629))
            else:
                self.assertEqual(row["status"], "clear")
                target = CHAMBER_SIDE if direction == "to_chamber" else MINE_SIDE
                self.assertLessEqual(math.dist(row["position"], target), 0.011)

    @patch("mine_check.corridor")
    def test_closed_open_closed_required_in_both_directions(self, loader):
        loader.return_value = scene(HIT), scene()
        self.assert_crossings(self.check(0, "matched"))
        self.file.write_text(json.dumps(TRACE | {"stand_states": [3, 4, 4]}))
        self.check(1, "mismatch")

    @patch("mine_check.corridor")
    def test_only_door_body_contact_away_from_the_endpoints_counts(self, loader):
        cases = {
            "blocked when lowered": (scene(HIT), scene(HIT)),
            "clear when shut": (scene(), scene()),
            "rock pile": (scene(Result("blocked", "body", 9, HIT.position, 1044)), scene()),
            "step": (scene(Result("blocked", "step", 9, HIT.position, 884629)), scene()),
            "embedded start": (scene(HIT, start=HIT), scene()),
        }
        for name, scenes in cases.items():
            with self.subTest(name=name):
                loader.return_value = scenes
                self.check(1, "mismatch")
        for shut in (scene(UNKNOWN), scene(HIT, start=UNKNOWN)):
            loader.return_value = shut, scene()
            self.check(2, "unknown")

    @patch("mine_check.corridor", side_effect=ValueError("missing geometry"))
    def test_bad_observations_and_unavailable_geometry_are_unknown(self, loader):
        self.file.unlink()
        self.check(2, "unknown")
        for bad in ({"world_id": 2173}, {"positions": STANDING_POINTS[::-1]}, {"stand_states": [3, 5, 3]}):
            self.file.write_text(json.dumps(TRACE | bad))
            self.check(2, "unknown")
        loader.assert_not_called()
        self.file.write_text(json.dumps(TRACE))
        self.check(2, "unknown")
        loader.assert_called_once()

    @unittest.skipUnless(CLIENT_INDEX, "requires build 16042")
    def test_installed_mine(self):
        self.assert_crossings(self.check(0, "matched", CLIENT_INDEX))
