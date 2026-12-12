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


@unittest.skipUnless(CLIENT_INDEX, "set WILDSTAR_CLIENT_INDEX to a local build 16042 ClientData.index")
class LabPilotTest(unittest.TestCase):
    def test_crossings_and_console_in_the_installed_archive(self):
        code, report = run_cli("pilot", index=CLIENT_INDEX)
        self.assertEqual((code, report["status"]), (0, "matched"), report)
        self.assertEqual(len(report["approaches"]), 4)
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
