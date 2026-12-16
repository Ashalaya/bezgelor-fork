"""The Day One mine evidence must include both directions in both door states."""

import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from mine import CHAMBER_SIDE, MINE_SIDE
from test_check_walk import run_cli
from test_mine_check import HIT, UNKNOWN, scene
from walk import Result


def evidence():
    # Only the initial setup command rounds the chamber-side height.
    start = (CHAMBER_SIDE[0], -1044.88, CHAMBER_SIDE[2])
    walks = []
    for target in (MINE_SIDE, CHAMBER_SIDE) * 2:
        positions = [[a + (b - a) * i / 16 for a, b in zip(start, target)] for i in range(17)]
        walks.append({"open": len(walks) >= 2, "positions": positions})
        start = target
    return {"build": 16042, "world_id": 51, "active_prop_id": 884629, "walks": walks}


class MineDayOneTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.file = Path(tmp.name, "mine-day-one.json")
        loader = patch("mine_check.corridor", return_value=(scene(HIT), scene()))
        self.loader = loader.start()
        self.addCleanup(loader.stop)

    def check(self, payload, code, status):
        if payload is not None:
            self.file.write_text(json.dumps(payload), encoding="utf-8")
        actual, report = run_cli("mine-day-one", str(self.file))
        self.assertEqual((actual, report["status"]), (code, status), report)
        self.assertFalse(report["client_confirmed"])
        return report.get("checks", [])

    def test_both_wire_directions_in_each_state(self):
        data = evidence()
        data["walks"][1]["positions"][5][1] += 0.0005  # within the wire tolerance
        rows = self.check(data, 0, "matched")
        self.assertEqual(len(rows), 4)
        for row, opened, direction in zip(rows, (False, False, True, True), ("to_mine", "to_chamber") * 2):
            self.assertIs(row["open"], opened)
            self.assertEqual((row["direction"], row["positions_sent"]), (direction, 16))
            self.assertTrue(row["matched"])
            if opened:
                self.assertEqual(row["status"], "clear")
            else:
                self.assertEqual((row["status"], row["reason"], row["source"]), ("blocked", "body", 884629))

    def test_missing_and_misidentified_evidence_is_unknown(self):
        self.check(None, 2, "unknown")
        self.file.write_text("{", encoding="utf-8")
        self.check(None, 2, "unknown")
        incomplete = evidence()
        del incomplete["build"]
        self.check(incomplete, 2, "unknown")
        for bad in ({"build": 1}, {"world_id": 2173}, {"active_prop_id": 1044},
                    {"quest_id": 3930}, {"walks": evidence()["walks"][:3]}):
            self.check(evidence() | bad, 2, "unknown")

    def test_every_step_and_state_must_match_the_rehearsal(self):
        walks = evidence()["walks"]
        for change in ({"open": True}, {"open": 0}, {"extra": 1}, {"positions": walks[0]["positions"][:-1]},
                       {"positions": walks[1]["positions"]}, {"positions": walks[2]["positions"]}):
            data = evidence()
            data["walks"][0].update(change)
            self.check(data, 2, "unknown")
        for bad in ([1, 2], [0, None, 0], [0, float("nan"), 0]):
            data = evidence()
            data["walks"][2]["positions"][8] = bad
            self.check(data, 2, "unknown")
        data = evidence()
        data["walks"][3]["positions"][8][0] += 0.0011
        self.check(data, 2, "unknown")

    def test_a_collision_mismatch_is_distinct_from_missing_coverage(self):
        rock = Result("blocked", "body", 9, HIT.position, 1044)
        for scenes in ((scene(rock), scene()), (scene(), scene()), (scene(HIT), scene(HIT))):
            self.loader.return_value = scenes
            rows = self.check(evidence(), 1, "mismatch")
            self.assertTrue(any(not row["matched"] for row in rows))
        self.loader.return_value = scene(HIT), scene(UNKNOWN)
        self.check(evidence(), 2, "unknown")
        self.loader.side_effect = ValueError("missing geometry")
        self.check(evidence(), 2, "unknown")
