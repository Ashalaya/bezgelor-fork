#!/usr/bin/env python3
"""
Tests for test_compare.py: the failures of a run against reference runs of main, in three groups, told by name
and message. Run:

    python3 -I tools/test_test_compare.py
"""
import io
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import test_compare as tc  # noqa: E402


def block(number, name, module, location, *message, kind="test"):
    lines = [f"  {number}) {kind} {name} ({module})", f"     {location}"]
    lines += [f"     {m}" for m in message]
    lines += ["     stacktrace:", f"       {location}: (test)", ""]
    return "\n".join(lines)


def log(*blocks, tests=100, failures=None):
    failures = len(blocks) if failures is None else failures
    return "\n".join(
        ["Running ExUnit with seed: 1", ""]
        + list(blocks)
        + ["Finished in 2.0 seconds", f"{tests} tests, {failures} failure{'' if failures == 1 else 's'}", ""]
    )


KITS = block(1, "Spellslinger", "BezgelorWorld.Combat.ClassKitsTest", "test/combat/class_kits_test.exs:195",
             "Assertion with == failed", "left:  50000000", "right: 49000000")
KITS_OTHER = block(1, "Spellslinger", "BezgelorWorld.Combat.ClassKitsTest", "test/combat/class_kits_test.exs:195",
                   "** (MatchError) no match of right hand side value: nil")
LOOT = block(2, "each party member's view", "BezgelorWorld.Loot.ZoneLootTest", "test/loot/zone_loot_test.exs:396",
             "Unexpectedly received message {:sent, :a, :server_entity_destroy, <<7, 0, 0, 32, 0>>}")
LOOT_AGAIN = block(1, "each party member's view", "BezgelorWorld.Loot.ZoneLootTest", "test/loot/zone_loot_test.exs:396",
                   "Unexpectedly received message {:sent, :a, :server_entity_destroy, <<58, 0, 0, 32, 0>>}")
DOORS = block(3, "the Dominion quest grants credit", "BezgelorWorld.Quest.OpeningDoorsTest",
              "test/quest/opening_doors_test.exs:318", "Assertion failed")


class ParseTests(unittest.TestCase):
    def test_a_block_gives_name_module_location_and_message(self):
        failures, summaries = tc.parse_log(log(KITS))
        self.assertEqual(summaries, [(100, 1)])
        [f] = failures
        self.assertEqual(f["name"], "BezgelorWorld.Combat.ClassKitsTest: test Spellslinger")
        self.assertEqual(f["location"], "test/combat/class_kits_test.exs:195")
        self.assertIn("left: 50000000", f["message"])
        self.assertNotIn("stacktrace", f["message"])

    def test_properties_and_log_lines_inside_a_block(self):
        text = log(
            "  1) property turning in is idempotent (BezgelorWorld.Quest.QuestInvariantsTest)\n"
            "     test/quest/quest_invariants_test.exs:170\n"
            "2026-12-19 10:01:42.321 [error] [Friends] presence failed: ** (DBConnection.OwnershipError)\n"
            "     Generated: 9829\n"
            "     ** (MatchError) no match of right hand side value:\n"
            "         {:error, :event_closed}\n"
            "     stacktrace:\n"
            "       x: (test)\n"
        )
        [f] = tc.parse_log(text)[0]
        self.assertEqual(f["kind"], "property")
        self.assertNotIn("9829", f["message"])
        self.assertNotIn("presence", f["message"])
        self.assertIn(":event_closed", f["message"])

    def test_volatile_parts_are_taken_out(self):
        a = tc.normalise("#PID<0.123.0> took 31 ms at 2026-12-19 10:01:42.321 <<1, 2>> 0xDEADBEEF seed 12")
        b = tc.normalise("#PID<0.999.0> took 1.5 s at 2027-01-01 00:00:00.000 <<9>> 0x1 seed 99")
        self.assertEqual(a, b)
        self.assertNotEqual(tc.normalise("left: 5"), tc.normalise("left: 6"))
        self.assertEqual(tc.normalise("left: 5", loose=True), tc.normalise("left: 6", loose=True))

    def test_lines_at_the_margin_are_not_the_message(self):
        text = (
            "  1) test a (M)\n     t/a_test.exs:1\n     Assertion failed\n"
            "CAND t/other_test.exs rc=2 3 tests, 2 failures\n"
            "2026-12-19 10:01:42.321 [error] noise\n"
            "10 tests, 1 failure\n"
        )
        [f] = tc.parse_log(text)[0]
        self.assertEqual(f["message"], "Assertion failed")

    def test_blocks_end_at_the_summary(self):
        failures, _ = tc.parse_log(log(KITS) + "\n  9) not a failure header (no)\n")
        self.assertEqual(len(failures), 1)


class CompareTests(unittest.TestCase):
    def runs(self, *texts):
        return [tc.parse_log(t)[0] for t in texts]

    def test_a_failure_not_on_main_is_new(self):
        groups = tc.compare(self.runs(log(), log()), tc.parse_log(log(KITS))[0])
        self.assertEqual([f["name"] for f in groups["new"]], ["BezgelorWorld.Combat.ClassKitsTest: test Spellslinger"])
        self.assertEqual(groups["also_on_main"], [])

    def test_one_that_fails_on_main_now_and_then_is_counted_not_new(self):
        main = self.runs(log(LOOT), log(), log(LOOT_AGAIN))
        groups = tc.compare(main, tc.parse_log(log(LOOT))[0])
        self.assertEqual(groups["new"], [])
        [f] = groups["also_on_main"]
        self.assertEqual((f["runs_with"], f["runs_total"]), (2, 3))

    def test_the_same_name_with_another_message_is_new(self):
        main = self.runs(log(KITS), log(KITS), log(KITS))
        groups = tc.compare(main, tc.parse_log(log(KITS_OTHER))[0])
        [f] = groups["new"]
        self.assertIn("another message", f["note"])
        self.assertEqual(groups["also_on_main"], [])
        # The one steady on main is gone from the run: it did not fail with its own message.
        self.assertEqual([g["name"] for g in groups["gone"]], [f["name"]])

    def test_gone_is_only_what_failed_in_every_main_run(self):
        main = self.runs(log(KITS, DOORS), log(KITS), log(KITS, DOORS))
        groups = tc.compare(main, tc.parse_log(log())[0])
        self.assertEqual([g["name"] for g in groups["gone"]], ["BezgelorWorld.Combat.ClassKitsTest: test Spellslinger"])

    def test_no_reference_runs_gives_no_gone(self):
        groups = tc.compare([], tc.parse_log(log(KITS))[0])
        self.assertEqual(groups["gone"], [])
        self.assertEqual(len(groups["new"]), 1)

    def test_a_failure_twice_in_the_run_is_one(self):
        groups = tc.compare(self.runs(log()), tc.parse_log(log(KITS, KITS))[0])
        self.assertEqual(len(groups["new"]), 1)


class CommandTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def write(self, name, text):
        path = os.path.join(self.dir.name, name)
        Path(path).write_text(text, encoding="utf-8")
        return path

    def run_cli(self, *argv):
        out = io.StringIO()
        with redirect_stdout(out):
            status = tc.main(list(argv))
        return status, out.getvalue()

    def test_exit_status_is_one_with_something_new_and_zero_without(self):
        m1, m2 = self.write("m1.log", log(LOOT)), self.write("m2.log", log())
        status, out = self.run_cli("--main", m1, m2, "--run", self.write("r.log", log(KITS)))
        self.assertEqual(status, 1)
        self.assertIn("new: 1", out)
        status, out = self.run_cli("--main", m1, m2, "--run", self.write("r2.log", log(LOOT)))
        self.assertEqual(status, 0)
        self.assertIn("also on main: 1", out)
        self.assertIn("[1 of 2 main runs]", out)

    def test_partition_logs_of_one_run_are_one_run(self):
        main = self.write("m.log", log())
        status, out = self.run_cli("--main", main, "--run", self.write("a.log", log(KITS)), self.write("b.log", log(DOORS)))
        self.assertEqual(status, 1)
        self.assertIn("new: 2", out)

    def test_a_log_without_a_summary_is_reported_incomplete(self):
        main = self.write("m.log", log())
        status, out = self.run_cli("--main", main, "--run", self.write("cut.log", "Running ExUnit\n  1) test a (M)\n"))
        self.assertIn("no summary line", out)
        self.assertEqual(status, 1)

    def test_a_missing_log_is_status_two(self):
        err = io.StringIO()
        sys.stderr, saved = err, sys.stderr
        try:
            status, _ = self.run_cli("--main", os.path.join(self.dir.name, "none.log"), "--run", "x.log")
        finally:
            sys.stderr = saved
        self.assertEqual(status, 2)

    def test_json_output(self):
        import json

        main = self.write("m.log", log())
        _, out = self.run_cli("--main", main, "--run", self.write("r.log", log(KITS)), "--json")
        data = json.loads(out)
        self.assertEqual(len(data["new"]), 1)
        self.assertEqual(data["gone"], [])


if __name__ == "__main__":
    unittest.main()
