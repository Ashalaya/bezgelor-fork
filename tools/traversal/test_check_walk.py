"""Exercise the command's JSON and exit status together."""

from contextlib import redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import check_walk


TRACE = {"world_id": 2173, "build": 16042, "mode": "walk", "positions": [[-2, -150, -80], [2, -150, -80]]}
A, B = (-40, -150, -309), (-40, -150, 16)
C, D = (40, -150, 16), (40, -150, -309)
FLOOR = [[A, B, C], [A, C, D]]
CLIENT_INDEX = os.environ.get("WILDSTAR_CLIENT_INDEX")


def run_cli(*args, index="dummy.index"):
    output = StringIO()
    with redirect_stdout(output):
        code = check_walk.main(["--index", index, *args])
    return code, json.loads(output.getvalue())


class TraceTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name, "walk.json")
        loader = patch("check_walk.load", return_value=(FLOOR, [-1, -1]))
        self.loader = loader.start()
        self.addCleanup(loader.stop)

    def trace(self, payload, code, status):
        if payload is not None:
            self.path.write_text(json.dumps(payload), encoding="utf-8")
        actual, report = run_cli("trace", str(self.path))
        self.assertEqual((actual, report["status"]), (code, status), report)
        return report

    def test_wall_blocks_a_walk_between_two_clear_endpoints(self):
        self.trace(TRACE, 0, "clear")
        wall = [(0, -150, -82), (0, -150, -78), (0, -146, -80)]
        self.loader.return_value = FLOOR + [wall], [-1, -1, 77]
        hit = self.trace(TRACE, 1, "blocked")
        self.assertEqual((hit["leg"], hit["source"]), (0, 77))

    def test_unsupported_or_invalid_trace_is_unknown(self):
        self.trace([], 2, "unknown")
        self.trace({"positions": TRACE["positions"]}, 2, "unknown")
        for changes in ({"world_id": 22}, {"build": 1}, {"mode": "teleport"}, {"jump": True}):
            with self.subTest(changes=changes):
                self.trace(TRACE | changes, 2, "unknown")
        for end in ([2, -150], [2, None, -80], [True, -150, -80], ["2", -150, -80],
                    [float("nan"), -150, -80], [10**400, -150, -80], [50, -150, -80]):
            with self.subTest(end=end):
                self.trace(TRACE | {"positions": [[-2, -150, -80], end]}, 2, "unknown")
        self.trace(TRACE | {"positions": [[0, -150, -80]]}, 2, "unknown")

    def test_missing_or_malformed_input_or_mesh_is_unknown(self):
        self.trace(None, 2, "unknown")
        for bad in ("{", '{"world_id":22,' + json.dumps(TRACE)[1:], "[" * 5000 + "]" * 5000):
            self.path.write_text(bad, encoding="utf-8")
            self.trace(None, 2, "unknown")
        for failure in (FileNotFoundError("index"), ValueError("invalid geometry")):
            self.loader.side_effect = failure
            self.trace(TRACE, 2, "unknown")

    def test_wrong_scene_cannot_pass_pilot(self):
        code, report = run_cli("pilot")
        self.assertNotEqual(code, 0)
        self.assertNotEqual(report["status"], "matched")

    def test_an_approach_failure_cannot_pass_the_pilot(self):
        controls = [{"status": "clear", "matched": True}]
        for status, expected in [("blocked", "mismatch"), ("unknown", "unknown")]:
            approaches = [{"status": status, "matched": False}]
            self.assertEqual(check_walk._baseline_status(controls + approaches), expected)

    def test_day_one_requires_both_complete_control_walks(self):
        files = self.path.parent
        points = [[0, -151.9, z] for z in range(-168, -159)]
        west = [[-30, y, z] for _, y, z in points]
        wall = [(0.1, -152, -165), (-2, -152, -165), (0.1, -149, -165)]
        floor = [[(x, -152, z) for x, _, z in face] for face in FLOOR]
        self.loader.return_value = floor + [wall], [-1, -1, 4911]

        def save(name, positions):
            (files / (name + ".json")).write_text(json.dumps(TRACE | {"positions": positions}), encoding="utf-8")

        def check(code, status):
            actual, report = run_cli("day-one", str(files))
            self.assertEqual((actual, report["status"]), (code, status), report)
            return report

        save("west", west)
        check(2, "unknown")
        for bad in (points[:-1], points[:2] + points[3:], west, points[::-1]):
            save("center", bad)
            check(2, "unknown")
        save("center", points)
        report = check(0, "matched")
        self.assertFalse(report["client_confirmed"])
        self.assertEqual([r["status"] for r in report["checks"]], ["blocked", "clear"])
        self.loader.return_value = floor, [-1, -1]
        check(1, "mismatch")
        save("roundtrip", points)
        check(2, "unknown")
        code, invalid = run_cli("day-one", str(files), "--crossing", str(files / "center.json"))
        self.assertEqual((code, invalid["status"]), (2, "unknown"))

    @patch("asyncio.sleep")
    def test_botkit_checks_intermediate_positions_and_turns(self, _sleep):
        wall = [(0, -150, -82), (0, -150, -78), (0, -146, -80)]
        self.loader.return_value = FLOOR + [wall], [-1, -1, 77]
        start = ("botkit", "--start", "-2", "-150", "-80")
        end = ("--to", "2", "-150", "-80")
        code, through = run_cli(*start, *end)
        self.assertEqual((code, through["source"], through["last_sent"]), (1, 77, [2, -150, -80]))
        self.assertGreater(through["positions_sent"], 2)
        code, around = run_cli(*start, "--to", "-2", "-150", "-76", "--to", "2", "-150", "-76", *end)
        self.assertEqual((code, around["status"]), (0, "clear"))

    def test_botkit_rejects_no_movement_and_invalid_destinations(self):
        for x in ("-2", "1000", "nan"):
            code, report = run_cli("botkit", "--start", "-2", "-150", "-80", "--to", x, "-150", "-80")
            self.assertEqual((code, report["status"]), (2, "unknown"))


@unittest.skipUnless(CLIENT_INDEX, "set WILDSTAR_CLIENT_INDEX to a local build 16042 ClientData.index")
class LabPilotTest(unittest.TestCase):
    def test_botkit_reports_arrival_even_when_the_path_intersects_the_monitor(self):
        for x, expected in (("0", (1, "blocked", 4911)), ("-30", (0, "clear", None))):
            code, report = run_cli("botkit", "--start", x, "-151.9", "-168",
                                   "--to", x, "-151.9", "-160", index=CLIENT_INDEX)
            self.assertEqual((code, report["status"], report["source"]), expected)
            self.assertEqual(report["positions_sent"], 11)
            self.assertEqual(report["last_sent"][2], -160)
            self.assertFalse(report["client_confirmed"])

    def test_crossings_and_console_in_the_installed_archive(self):
        code, report = run_cli("pilot", index=CLIENT_INDEX)
        self.assertEqual((code, report["status"]), (0, "matched"), report)
        self.assertEqual(len(report["approaches"]), 4)
        self.assertEqual({(r["route"], r["direction"], r["status"]) for r in report["approaches"]},
                         {(side, way, "clear") for side in ("entrance", "pad") for way in ("outbound", "return")})
        cases = {(r["route"], r["direction"], r["step"]): r for r in report["checks"]}
        self.assertEqual(len(report["checks"]), 13)
        for direction, monitor in (("outbound", 4911), ("return", 4517)):
            for step in (0.50, 0.60):
                center = cases["center", direction, step]
                self.assertEqual((center["status"], center["source"]), ("blocked", monitor))
                for ramp in ("west", "east"):
                    self.assertEqual(cases[ramp, direction, step]["status"], "clear" if step == 0.60 else "blocked")
        console = cases["console", "outbound", 0.60]
        self.assertEqual((console["status"], console["source"]), ("blocked", 4925))
