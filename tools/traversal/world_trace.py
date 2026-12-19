#!/usr/bin/env python3
"""Check a manual XYZ route, a walk JSON file or Day One JSONL against client geometry."""

import argparse
from dataclasses import asdict
from itertools import chain
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from roundtrip import unique_fields
from world_geometry import BUILD, WorldGeometry, _BAD_DATA

# Only report known Day One interruption codes. Never echo arbitrary input fields.
_INTERRUPTED = {
    "server_change_world", "server_loading_screen", "server_movement_control",
    "server_movement_control_remove", "server_resurrection_show", "server_entity_command",
    "invalid_movement", "missing_step", "time_budget", "zone_mismatch",
}


class _Parser(argparse.ArgumentParser):
    def error(self, message):
        raise ValueError(message)


def _arguments(argv):
    parser = _Parser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--index", required=True, type=Path, help="build 16042 Patch/ClientData.index")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--file", type=Path, help="Day One .jsonl or a single walk .json")
    mode.add_argument("--world", type=int, help="world ID for a manual walk")
    parser.add_argument("--start", type=float, nargs=3, metavar=("X", "Y", "Z"))
    parser.add_argument("--to", type=float, nargs=3, action="append", metavar=("X", "Y", "Z"))
    parser.add_argument("--door", type=int, nargs=2, action="append", metavar=("PROP_ID", "STAND_STATE"),
                        help="observed settled state 3 or 4 for a manual walk, repeat per door")
    args = parser.parse_args(argv)
    if args.file is not None:
        if args.start or args.to or args.door:
            raise ValueError("--file cannot be combined with manual walk options")
    elif not args.start or not args.to:
        raise ValueError("--world requires --start and at least one --to")
    states = {}
    for uid, state in args.door or ():
        if not 0 < uid < 2**64 or state not in (3, 4) or uid in states:
            raise ValueError("expected one state (3 or 4) per positive 64-bit prop ID")
        states[uid] = state
    return args, states


def _unknown(reason, world=None, instance=None):
    return dict(world_id=world, instance_id=instance, status="unknown", reason=reason,
                source=None, surface=None, initial_height_mismatch=False, leg=None, position=None)


def _check(geometry, row, *, day_one=False, states=None):
    if not isinstance(row, dict):
        return _unknown("expected a walk object")
    world, instance = row.get("world_id"), row.get("instance_id")
    if type(world) is not int or not 0 < world < 2**32:
        return _unknown("invalid or missing world_id")
    if (day_one or "instance_id" in row) and (type(instance) is not int or not 0 <= instance < 2**64):
        return _unknown("invalid or missing instance_id", world)
    if type(row.get("build")) is not int or row["build"] != BUILD:
        return _unknown(f"expected build {BUILD}", world, instance)
    fields = row.keys() - {"world_id", "instance_id", "build", "mode"}
    if row.get("mode") == "unknown" and fields == {"reason"}:
        reason = row["reason"]
        if isinstance(reason, str) and reason in _INTERRUPTED:
            return _unknown(reason, world, instance)
    if row.get("mode") != "walk" or fields != {"positions"}:
        return _unknown("expected a complete walk record", world, instance)
    points = row["positions"]
    if (not isinstance(points, list) or len(points) < 2
            or any(not isinstance(p, list) or len(p) != 3
                   or any(type(v) not in (int, float) or not -32768 <= v <= 32768 for v in p)
                   for p in points)):
        return _unknown("expected at least two finite in-map XYZ positions", world, instance)
    if all(p == points[0] for p in points):
        return _unknown("no movement", world, instance)
    result = geometry.check(world, points, states=states)
    surface = None
    if result.source is not None:
        if result.source == 0:
            surface = "terrain"
        elif result.source < 0:
            surface = "structure"
        else:
            surface = "prop"
    start = (result.reason == "step" and result.leg == 0
             and all(points[0][i] == result.position[i] for i in (0, 2)))
    return dict(world_id=world, instance_id=instance, surface=surface,
                initial_height_mismatch=start, **asdict(result))


def _records(geometry, path):
    # Day One writes one newline-terminated object per leg. A blank line or
    # truncated final write must not silently disappear from a passing run.
    day_one = path.suffix.lower() == ".jsonl"
    with path.open("rb") as stream:
        for raw in stream if day_one else (stream.read(),):
            if day_one and not raw.endswith(b"\n"):
                yield _unknown("incomplete JSONL record")
                continue
            try:
                row = json.loads(raw.decode("utf-8-sig"), object_pairs_hook=unique_fields)
            except (ValueError, RecursionError, OverflowError):
                yield _unknown("malformed or duplicate JSON field")
                continue
            yield _check(geometry, row, day_one=day_one)


def _results(argv):
    try:
        args, states = _arguments(argv)
        with WorldGeometry(args.index) as geometry:
            if args.file is not None:
                yield from _records(geometry, args.file)
            else:
                row = dict(world_id=args.world, build=BUILD, mode="walk", positions=[args.start, *args.to])
                yield _check(geometry, row, states=states)
    except OSError as error:
        yield _unknown(error.strerror or "could not read input")
    except _BAD_DATA as error:
        yield _unknown(str(error))


def main(argv=None):
    totals = {"clear": 0, "blocked": 0, "unknown": 0}
    rows = _results(argv)
    first = next(rows, _unknown("empty trace"))
    print(f'{{"build": {BUILD}, "client_confirmed": false, "legs": [')
    for index, row in enumerate(chain([first], rows), 1):
        totals[row["status"]] += 1
        print("," if index > 1 else "", json.dumps(dict(index=index, **row), allow_nan=False))
    status = "unknown" if totals["unknown"] else "blocked" if totals["blocked"] else "clear"
    print('], "totals":', json.dumps(totals), ', "status":', json.dumps(status), '}')
    return {"clear": 0, "blocked": 1, "unknown": 2}[status]


if __name__ == "__main__":
    sys.exit(main())
