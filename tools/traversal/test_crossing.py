"""Opt-in checks for a complete Bot Kit walk through the upper lab."""

import math
import unittest
from unittest.mock import Mock, patch

from crossing import crossing, simplify
from test_check_walk import CLIENT_INDEX, run_cli
from walk import Result


class RouteTest(unittest.TestCase):
    def test_simplification_keeps_height_changes_and_corners(self):
        points = [[0, 0, 0], [1, 0.01, 0], [2, 0, 0], [3, 1, 0], [3, 1, 2]]
        self.assertEqual(simplify(points), [points[0], *points[2:]])

    def test_plans_do_not_pass_until_sent_positions_are_checked(self):
        scene = Mock()
        start, end = [0, -147.93, -304], [0, -143.93, 0]
        good = Result("clear", "static geometry", 0, tuple(end))
        bad = Result("blocked", "body", 1, (0, -151, -165), 4911)
        scene.project.return_value = good, [start, end]
        scene.check.side_effect = [bad, bad, good]
        trace = [start, [0, -151, -165], end]
        with patch("botkit_walk.simulate", return_value=trace):
            report = crossing(scene, 2173)
        self.assertEqual((report["route"], report["status"]), ("east", "clear"))
        self.assertEqual([a["status"] for a in report["attempts"]], ["blocked", "blocked", "clear"])
        self.assertEqual(scene.check.call_count, 3)
        scene.check.assert_called_with(trace)

    def test_missing_coverage_or_wrong_destination_never_produces_waypoints(self):
        scene = Mock()
        wrong = Result("clear", "static geometry", 0, (0, -148, 0))
        missing = Result("unknown", "no walkable surface", 0, (0, -150, -100))
        blocked = Result("blocked", "body", 0, (0, -151, -165))
        scene.project.side_effect = [(blocked, []), (missing, []), (wrong, [])]
        report = crossing(scene, 2173)
        self.assertEqual(report["status"], "unknown")
        self.assertNotIn("waypoints", report)
        scene.check.assert_not_called()


@unittest.skipUnless(CLIENT_INDEX, "set WILDSTAR_CLIENT_INDEX to a local build 16042 ClientData.index")
class CrossingTest(unittest.TestCase):
    @patch("asyncio.sleep")
    def test_auto_takes_west_both_ways_and_explicit_east_stays_east(self, _sleep):
        for args, route, start_z, end_z in (
            ((), "west", -304, 0),
            (("--via", "auto", "--return"), "west", 0, -304),
            (("--via", "east"), "east", -304, 0),
            (("--via", "east", "--return"), "east", 0, -304),
        ):
            with self.subTest(args=args):
                code, report = run_cli("crossing", *args, index=CLIENT_INDEX)
                self.assertEqual((code, report["status"]), (0, "clear"), report)
                self.assertFalse(report["client_confirmed"])
                self.assertEqual(report["route"], route)
                attempts = [(a["route"], a["status"]) for a in report["attempts"]]
                expected = [("center", "blocked")] if route == "west" else []
                self.assertEqual(attempts, expected + [(route, "clear")])

                points = report["waypoints"]
                self.assertEqual(points[0][2], start_z)
                self.assertEqual(points[-1][2], end_z)
                ramp_x = -30 if route == "west" else 30
                self.assertTrue(any(x == ramp_x and -172 <= z <= -95 for x, _, z in points))
                self.assertGreater(report["positions_sent"], len(points) - 1)
                self.assertLessEqual(math.dist(report["last_sent"], points[-1]), 0.011)

    @patch("asyncio.sleep")
    def test_explicit_center_does_not_fall_back_to_a_ramp(self, _sleep):
        code, report = run_cli("crossing", "--via", "center", index=CLIENT_INDEX)
        self.assertEqual((code, report["status"]), (1, "blocked"), report)
        self.assertFalse(report["client_confirmed"])
        attempts = [(a["route"], a["status"]) for a in report["attempts"]]
        self.assertEqual(attempts, [("center", "blocked")])
