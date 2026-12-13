"""Check world_trace's JSON and exit status together without needing a client."""

from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import call, patch

from walk import Result
import world_trace

POINTS = [[1, 2, 3], [4, 5, 6]]
WALK = {"world_id": 11, "build": 16042, "mode": "walk", "positions": POINTS}
LEG = WALK | {"instance_id": 7}
MANUAL = ["--world", "11", "--start", "1", "2", "3", "--to", "4", "5", "6"]
CLEAR = Result("clear", "static geometry", 0, (4, 5, 6))
BLOCKED = Result("blocked", "body", 0, (2, 3, 4), 95)


def run(*args):
    output = StringIO()
    with redirect_stdout(output):
        code = world_trace.main(["--index", "dummy.index", *args])
    return code, json.loads(output.getvalue())


class TraceTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name, "walk.jsonl")
        self.geometry = self.enterContext(patch("world_trace.WorldGeometry"))
        self.check = self.geometry.return_value.__enter__.return_value.check
        self.check.return_value = CLEAR

    def trace(self, data):
        self.path.write_bytes(data)
        return run("--file", str(self.path))

    def test_manual_waypoints_and_multiple_observed_states(self):
        code, report = run(*MANUAL, "--to", "-5", "6", "7", "--door", "95", "3",
                           "--door", str(2**40), "4")
        self.check.assert_called_once_with(11, POINTS + [[-5, 6, 7]], states={95: 3, 2**40: 4})
        self.assertEqual((code, report["status"]), (0, "clear"))
        self.assertFalse(report["client_confirmed"])
        self.assertEqual(report["totals"], {"clear": 1, "blocked": 0, "unknown": 0})
        self.geometry.return_value.__exit__.assert_called_once()

    def test_malformed_arguments_never_pass(self):
        for args in ([], ["--world", "11"], MANUAL[:-1], MANUAL[:-1] + ["nan"],
                     MANUAL + ["--door", "95", "5"], MANUAL + ["--door", "95", "3", "--door", "95", "4"],
                     MANUAL + ["--door", "0", "3"], MANUAL + ["--door", str(2**64), "3"],
                     MANUAL + ["--file", "trace"], ["--file", "trace", "--door", "95", "4"]):
            with self.subTest(args=args):
                code, report = run(*args)
                self.assertEqual((code, report["status"]), (2, "unknown"))
        self.check.assert_not_called()

    def test_starting_height_is_distinct_from_an_object_hit(self):
        self.check.side_effect = [Result("blocked", "step", 0, (1, -2, 3), 0),
                                  Result("blocked", "body", 0, (2, 3, 4), -62), BLOCKED, CLEAR]
        code, report = self.trace((json.dumps(LEG).encode() + b"\n") * 4)
        self.assertEqual(code, 1)
        self.assertEqual([r["surface"] for r in report["legs"]], ["terrain", "structure", "prop", None])
        self.assertEqual([r["initial_height_mismatch"] for r in report["legs"]], [True, False, False, False])

    def test_standalone_record_with_or_without_instance(self):
        self.path = self.path.with_suffix(".json")
        for row in (WALK, LEG):
            code, report = self.trace(json.dumps(row, indent=2).encode("utf-8-sig"))
            self.assertEqual(code, 0)
            self.assertEqual(report["legs"][0]["instance_id"], row.get("instance_id"))

    def test_lanes_are_independent_and_keep_the_failing_segment_and_source(self):
        self.check.side_effect = [BLOCKED, CLEAR]
        other = LEG | {"world_id": 12, "instance_id": 2, "positions": POINTS[::-1]}
        code, report = self.trace((json.dumps(LEG) + "\n" + json.dumps(other) + "\n").encode())
        self.assertEqual((code, report["status"]), (1, "blocked"))
        self.assertEqual(report["totals"], {"clear": 1, "blocked": 1, "unknown": 0})
        first, second = report["legs"]
        self.assertEqual((first["index"], first["world_id"], first["instance_id"]), (1, 11, 7))
        self.assertEqual((first["leg"], first["source"], first["position"]), (0, 95, [2, 3, 4]))
        self.assertEqual((second["index"], second["status"]), (2, "clear"))
        self.assertEqual(self.check.call_args_list, [call(11, POINTS, states=None),
                                                    call(12, POINTS[::-1], states=None)])

    def test_unknown_dominates_blocked_and_processing_resumes_after_malformed_line(self):
        self.check.side_effect = [BLOCKED, Result("unknown", "missing tile", 0, (4, 5, 6)), CLEAR]
        interrupted = {"world_id": 11, "build": 16042, "instance_id": 7,
                       "mode": "unknown", "reason": "server_change_world"}
        line = json.dumps(LEG).encode() + b"\n"
        code, report = self.trace(line + b"{\n" + json.dumps(interrupted).encode() + b"\n" + line * 2)
        self.assertEqual((code, report["status"]), (2, "unknown"))
        self.assertEqual(report["totals"], {"clear": 1, "blocked": 1, "unknown": 3})
        self.assertEqual(report["legs"][2]["reason"], "server_change_world")
        self.assertEqual(report["legs"][3]["reason"], "missing tile")
        self.assertEqual(report["legs"][4]["status"], "clear")

    def test_incomplete_or_ambiguous_input_cannot_clear(self):
        fields = [WALK, LEG | {"instance_id": False}, LEG | {"build": 1}, LEG | {"world_id": 1.5},
                  LEG | {"mode": "jump"}, LEG | {"extra": "untrusted"}, LEG | {"positions": [POINTS[0]]}]
        fields.extend(LEG | {"positions": [POINTS[0], p]} for p in (
            None, [0, 1], POINTS[0], [1, 2, True], [1, 2, 10**400], [1, 2, float("nan")], [1, 2, "3"]))
        line = json.dumps(LEG).encode()
        for data in [b"", b"\xff\n", b"\n", line, line + b"\n{", b"[" * 5000 + b"\n",
                     b'{"mode":"jump",' + line[1:] + b"\n", *(json.dumps(r).encode() + b"\n" for r in fields)]:
            with self.subTest(data=data[:80]):
                code, report = self.trace(data)
                self.assertEqual((code, report["status"]), (2, "unknown"))
                self.assertNotIn("untrusted", str(report))

    def test_missing_trace_and_invalid_archive_are_unknown(self):
        self.assertEqual(run("--file", str(self.path))[0], 2)
        self.geometry.side_effect = ValueError("wrong build")
        code, report = run(*MANUAL)
        self.assertEqual(code, 2)
        self.assertEqual(report["legs"][0]["reason"], "wrong build")
        self.check.assert_not_called()
