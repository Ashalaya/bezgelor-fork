"""Check the Explorer Door comparison independently of the upper lab."""

import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

from door_check import IDENTITY, STANDING_POINTS
from test_check_walk import run_cli


TRACE = IDENTITY | {"stand_states": [3, 4, 3], "positions": STANDING_POINTS}
ROCK = np.array([[[3928., -1047., -3850.], [3928., -1047., -3838.], [3928., -1040., -3844.]]])
LOWERED = ROCK - [0, 20, 0]


class ContactTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.file = Path(tmp.name) / "door.json"
        self.file.write_text(json.dumps(TRACE), encoding="utf-8")

    def check(self, code, status, index="dummy.index"):
        with patch("check_walk.load", side_effect=AssertionError("unexpected lab load")):
            actual, report = run_cli("door", str(self.file), index=index)
        self.assertEqual((actual, report["status"]), (code, status), report)
        self.assertFalse(report["traversal_verified"])
        self.assertFalse(report["client_confirmed"])
        self.assertEqual(report["world_id"], 51)
        return report

    @patch("door_check.load_states", return_value=(ROCK, LOWERED))
    def test_door_opens_and_recloses(self, loader):
        report = self.check(0, "matched")
        self.assertEqual([r["door_contact"] for r in report["checks"]], [True, False, True])
        for meshes in ((LOWERED, ROCK), (ROCK, ROCK), (LOWERED, LOWERED)):
            loader.return_value = meshes
            self.check(1, "mismatch")
        loader.return_value = (ROCK, LOWERED)
        self.file.write_text(json.dumps(TRACE | {"stand_states": [3, 4, 4]}))
        self.check(1, "mismatch")

    @patch("door_check.load_states", return_value=(ROCK + [9.5, 0, 4], LOWERED))
    def test_start_inside_the_rock_cannot_count_as_a_crossing(self, _loader):
        report = self.check(1, "mismatch")
        self.assertTrue(report["checks"][0]["endpoint_contacts"][0])

    @patch("door_check.load_states", side_effect=ValueError("missing mesh"))
    def test_unusable_or_misidentified_observations_are_unknown(self, loader):
        for bad in ({"world_id": 2173}, {"active_prop_id": 10}, {"build": 1}, {"positions": []},
                    {"positions": STANDING_POINTS[::-1]}, {"stand_states": [3, 4]},
                    {"stand_states": [3, 5, 3]}, {"stand_states": [3, None, 3]}):
            self.file.write_text(json.dumps(TRACE | bad))
            self.check(2, "unknown")
        self.file.write_text('{"build": 1,' + json.dumps(TRACE)[1:])
        self.check(2, "unknown")
        loader.assert_not_called()
        self.file.write_text(json.dumps(TRACE))
        self.check(2, "unknown")
        loader.assert_called_once()

    @unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "requires build 16042")
    def test_installed_door_against_the_two_lever_positions(self):
        report = self.check(0, "matched", os.environ["WILDSTAR_CLIENT_INDEX"])
        self.assertEqual([r["mesh"] for r in report["checks"]], [0, 1, 0])
        self.assertEqual([r["door_contact"] for r in report["checks"]], [True, False, True])
