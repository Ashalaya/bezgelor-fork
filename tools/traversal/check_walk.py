#!/usr/bin/env python3
"""Check a walk, plan a lab crossing or compare the Explorer Door states."""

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
from crossing import ENTRY_SIDE, PAD_SIDE, START_HEIGHTS, crossing, passage
from roundtrip import check_roundtrip, unique_fields

WORLD = 2173
BUILD = 16042
LOWER, UPPER = (-42, -154, -310), (42, -138, 17)


def read_trace(path):
    data = json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_fields)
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


def _baseline_status(rows):
    if any(row["status"] == "unknown" for row in rows):
        return "unknown"
    return "matched" if all(row["matched"] for row in rows) else "mismatch"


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
            for side in ("west", "east"):
                expected = ({"status": "clear"} if step == 0.60 else
                            {"status": "blocked", "reason": "step", "source": -2 if reverse else -3})
                measure(side, passage(side), step, reverse, expected)
        # Each approach was walked separately. Keep those results distinct.
        measure("entrance", [(0, -304), ENTRY_SIDE], 0.60, reverse, {"status": "clear"}, group=approaches)
        measure("pad", [PAD_SIDE, (0, 0)], 0.60, reverse, {"status": "clear"}, group=approaches)
    measure("console", [ENTRY_SIDE, (-29.66, -187.13)], 0.60, False,
            {"status": "blocked", "reason": "body", "source": 4925})
    return {"status": _baseline_status(checks + approaches), "checks": checks, "approaches": approaches}


def day_one(scene, directory, plan=None):
    """Compare the two measured Day One walks, including their intermediate wire positions."""
    rows = []
    for route, x in (("center", 0), ("west", -30)):
        points = read_trace(directory / (route + ".json"))
        # Allow float32 roundoff in the server and packet positions. Reject
        # swapped files, partial legs and shortcuts before looking for a hit.
        if (len(points) < 3 or abs(points[0][2] + 168) > 0.001 or abs(points[-1][2] + 160) > 0.001
                or any(abs(px - x) > 0.001 or abs(py + 151.9) > 0.001 for px, py, _ in points)
                or any(not 0 < b[2] - a[2] <= 1.201 for a, b in zip(points, points[1:]))):
            raise ValueError(f"expected a complete {route} Day One walk")
        result = scene.check(points)
        expected = ({"status": "blocked", "reason": "body", "source": 4911}
                    if route == "center" else {"status": "clear"})
        row = dict(route=route, positions_sent=len(points) - 1, last_sent=points[-1],
                   expected=expected, **asdict(result))
        row["matched"] = all(row[k] == v for k, v in expected.items())
        rows.append(row)
    trip = directory / "roundtrip.json"
    if plan is not None:
        rows.append(check_roundtrip(scene, plan, read_trace(trip)))
    elif trip.exists():
        raise ValueError("provide the outbound plan with --crossing to check roundtrip.json")
    return {"status": _baseline_status(rows), "checks": rows}


def check_lab(args):
    if args.command == "trace":
        body = Body(step=args.step)
        points = read_trace(args.file)
    scene = Scene(*load(args.index), LOWER, UPPER)
    if args.command == "pilot":
        return pilot(scene)
    if args.command == "crossing":
        return crossing(scene, WORLD, args.via, args.reverse)
    if args.command == "day-one":
        return day_one(scene, args.directory, args.crossing)

    details = {}
    if args.command == "botkit":
        from botkit_walk import simulate

        body = Body()
        for point in [args.start, *args.to]:
            if not all(lo <= value <= hi for lo, value, hi in zip(LOWER, point, UPPER)):
                raise ValueError("Bot Kit waypoint outside the lab")
        points = simulate(WORLD, args.start, args.to)
        details.update(positions_sent=len(points) - 1, last_sent=points[-1])
    return dict(body=asdict(body), **asdict(scene.check(points, body)), **details)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", required=True, help="build 16042 Patch/ClientData.index")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("pilot", help="compare the crossing with the static model baseline")
    door = commands.add_parser("door", help="compare closed and open Explorer Door contact in world 51")
    door.add_argument("file", type=Path)
    mine = commands.add_parser("mine", help="replay a fixed Bot Kit path at each settled door state")
    mine.add_argument("file", type=Path, help="Explorer Door test export")
    connected = commands.add_parser("mine-day-one", help="check two connected round trips through the mine")
    connected.add_argument("file", type=Path, help="Day One mine walks.json")
    route = commands.add_parser("crossing", help="find and replay a ground-following Bot Kit crossing")
    route.add_argument("--via", choices=("auto", "center", "west", "east"), default="auto")
    route.add_argument("--return", dest="reverse", action="store_true", help="walk from the pad to the entrance")
    day = commands.add_parser("day-one", help="check the two exported Elixir Day One walks")
    day.add_argument("directory", type=Path)
    day.add_argument("--crossing", type=Path, help="outbound Bot Kit plan for the recorded round trip")
    trace = commands.add_parser("trace", help="validate one continuous XYZ walk")
    trace.add_argument("file", type=Path)
    trace.add_argument("--step", type=float, default=Body.step, help="maximum rise or drop in metres")
    bot = commands.add_parser("botkit", help="run Bot Kit offline at walking speed and check its sent positions")
    bot.add_argument("--start", required=True, type=float, nargs=3, metavar=("X", "Y", "Z"))
    bot.add_argument("--to", required=True, type=float, nargs=3, action="append", metavar=("X", "Y", "Z"))
    args = parser.parse_args(argv)
    report = {"command": args.command, "client_confirmed": False}
    try:
        if args.command in ("door", "mine", "mine-day-one"):
            from door_check import IDENTITY as identity

            if args.command == "door":
                from door_check import compare
                scope = "Explorer Door contact only"
            elif args.command == "mine":
                from mine_check import compare
                scope = "offline Bot Kit walk on one First Strike Mine line"
            else:
                from mine_check import WALK_IDENTITY as identity, day_one as compare
                scope = "connected Day One walks on one First Strike Mine line"
            report.update(identity, scope=scope, traversal_verified=False,
                          mesh_mapping="derived for settled states")
            report.update(compare(args.index, args.file))
        else:
            report.update(scope="static first-state geometry", world_id=WORLD, build=BUILD)
            report.update(check_lab(args))
    except (ValueError, OSError, OverflowError, RecursionError, ImportError) as error:
        report.update(status="unknown", reason=str(error))
    print(json.dumps(report, indent=2, allow_nan=False))
    return {"clear": 0, "matched": 0, "blocked": 1, "mismatch": 1, "unknown": 2}[report["status"]]


if __name__ == "__main__":
    sys.exit(main())
