#!/usr/bin/env python3
"""Check one recorded walk or run the Exo-Lab Prime static crossing regressions."""

import argparse
from dataclasses import asdict
import json
import math
from pathlib import Path
import sys

# Allow isolated mode (-I) without installing the test tooling.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from exolab import load
from walk import Body, Scene

WORLD = 2173
BUILD = 16042
LOWER, UPPER = (-42, -154, -310), (42, -138, 17)
# Hand-selected XZ paths. Measure the crossing independently of the pads.
ENTRY_SIDE, PAD_SIDE = (0, -215), (0, -50)
START_HEIGHTS = {ENTRY_SIDE: -152.12, PAD_SIDE: -147.69, (0, -304): -147.93, (0, 0): -143.93}


def _unique_fields(pairs):
    record = dict(pairs)
    if len(record) != len(pairs):
        raise ValueError("duplicate trace field")
    return record


def read_trace(path):
    data = json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=_unique_fields)
    if not isinstance(data, dict) or data.keys() != {"world_id", "build", "mode", "positions"}:
        raise ValueError("expected exactly world_id, build, mode and positions")
    if data["world_id"] != WORLD or data["build"] != BUILD or data["mode"] != "walk":
        raise ValueError("only walking in world 2173, build 16042 is covered")
    points = data["positions"]
    if not isinstance(points, list) or len(points) < 2:
        raise ValueError("a walk needs at least two positions")
    for i, point in enumerate(points):
        if (not isinstance(point, list) or len(point) != 3
                or not all(type(v) in (int, float) and math.isfinite(v) for v in point)):
            raise ValueError(f"position {i} must be a finite XYZ triple")
    return points


def _pilot_status(checks, approaches):
    all_rows = checks + approaches
    if any(row["status"] == "unknown" for row in all_rows):
        return "unknown"
    return "matched" if all(row["matched"] for row in all_rows) else "mismatch"


def pilot(scene):
    """Check the two ramps, a central shortcut and a console approached diagonally."""
    checks, approaches = [], []

    def measure(route, path, step, reverse, expected, *, group=checks):
        if reverse:
            path = path[::-1]
        result = scene.check(path, Body(step=step), start_y=START_HEIGHTS[path[0]])
        row = dict(route=route, step=step, direction="return" if reverse else "outbound",
                   **asdict(result))
        row["expected"] = expected
        row["matched"] = all(row[k] == v for k, v in expected.items())
        group.append(row)

    for reverse in (False, True):
        for step in (0.60, 0.50):
            measure("center", [ENTRY_SIDE, PAD_SIDE], step, reverse,
                    {"status": "blocked", "reason": "body", "source": 4517 if reverse else 4911})
            for side, x in (("west", -30), ("east", 30)):
                path = [ENTRY_SIDE, (x, -172), (x, -137), (x, -127), (x, -95), PAD_SIDE]
                expected = ({"status": "clear"} if step == 0.60 else
                            {"status": "blocked", "reason": "step", "source": -2 if reverse else -3})
                measure(side, path, step, reverse, expected)
        # Each approach was walked separately. Keep those results distinct.
        measure("entrance", [(0, -304), ENTRY_SIDE], 0.60, reverse, {"status": "clear"}, group=approaches)
        measure("pad", [PAD_SIDE, (0, 0)], 0.60, reverse, {"status": "clear"}, group=approaches)
    measure("console", [ENTRY_SIDE, (-29.66, -187.13)], 0.60, False,
            {"status": "blocked", "reason": "body", "source": 4925})
    return {"status": _pilot_status(checks, approaches), "checks": checks, "approaches": approaches}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", required=True, help="build 16042 Patch/ClientData.index")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("pilot", help="compare the crossing with the static model baseline")
    trace = commands.add_parser("trace", help="validate one continuous XYZ walk")
    trace.add_argument("file", type=Path)
    trace.add_argument("--step", type=float, default=Body.step, help="maximum rise or drop in metres")
    bot = commands.add_parser("botkit", help="run Bot Kit offline at walking speed and check its sent positions")
    bot.add_argument("--start", required=True, type=float, nargs=3, metavar=("X", "Y", "Z"))
    bot.add_argument("--to", required=True, type=float, nargs=3, action="append", metavar=("X", "Y", "Z"))
    args = parser.parse_args(argv)
    report = {"scope": "static first-state geometry", "world_id": WORLD, "build": BUILD,
              "command": args.command, "client_confirmed": False}
    try:
        if args.command == "trace":
            body = Body(step=args.step)
            points = read_trace(args.file)
        scene = Scene(*load(args.index), LOWER, UPPER)
        if args.command == "pilot":
            report.update(pilot(scene))
        else:
            if args.command == "botkit":
                from botkit_walk import simulate

                body = Body()
                for point in [args.start, *args.to]:
                    if not all(lo <= value <= hi for lo, value, hi in zip(LOWER, point, UPPER)):
                        raise ValueError("Bot Kit waypoint outside the lab")
                points = simulate(WORLD, args.start, args.to)
                report.update(positions_sent=len(points) - 1, last_sent=points[-1])
            report["body"] = asdict(body)
            report.update(asdict(scene.check(points, body)))
    except (ValueError, OSError, OverflowError, RecursionError, ImportError) as error:
        report.update(status="unknown", reason=str(error))
    print(json.dumps(report, indent=2, allow_nan=False))
    return {"clear": 0, "matched": 0, "blocked": 1, "mismatch": 1, "unknown": 2}[report["status"]]


if __name__ == "__main__":
    sys.exit(main())
