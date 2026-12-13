"""Replay offline Bot Kit walks or connected Day One walks through the mine."""

from dataclasses import asdict
import json
import math

from door_check import EXPECTED_STATES, IDENTITY, MESH, PROP_ID, read_states
from mine import CHAMBER_SIDE, MINE_SIDE, corridor
from roundtrip import unique_fields
from walk import Body

WALK_IDENTITY = {k: IDENTITY[k] for k in ("world_id", "build", "active_prop_id")}


def _walk(scene, direction, points, expect_clear):
    # Checking both directions also checks both endpoints for overlap.
    start = scene.check([points[0], points[0]])
    result = scene.check(points)
    matches = (result.status == "clear" if expect_clear else
               (result.status, result.reason, result.source) == ("blocked", "body", PROP_ID))
    return dict(direction=direction, start_status=start.status, positions_sent=len(points) - 1,
                matched=start.status == "clear" and matches, **asdict(result))


def _report(rows):
    status = "matched" if all(r["matched"] for r in rows) else "mismatch"
    if any("unknown" in (r["status"], r["start_status"]) for r in rows):
        status = "unknown"
    return dict(status=status, checks=rows, body=asdict(Body()),
                mine_side=MINE_SIDE, chamber_side=CHAMBER_SIDE)


def compare(index, trace):
    from botkit_walk import simulate

    states = read_states(trace)
    scenes = corridor(index)
    # Use identical wire positions for the three states. These are proposed
    # walks, independent of the two standing points in the lever tests.
    paths = {
        "to_chamber": simulate(IDENTITY["world_id"], MINE_SIDE, [CHAMBER_SIDE]),
        "to_mine": simulate(IDENTITY["world_id"], CHAMBER_SIDE, [MINE_SIDE]),
    }
    rows = []
    for state, expected in zip(states, EXPECTED_STATES):
        scene = scenes[MESH[state]]
        for direction, points in paths.items():
            row = _walk(scene, direction, points, expected == 4)
            row.update(stand_state=state, expected_state=expected, mesh=MESH[state],
                       matched=state == expected and row["matched"])
            rows.append(row)
    return _report(rows)


def _read_walks(trace):
    data = json.loads(trace.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_fields)
    if (not isinstance(data, dict) or data.keys() != WALK_IDENTITY.keys() | {"walks"}
            or any(data[k] != value for k, value in WALK_IDENTITY.items())
            or not isinstance(data["walks"], list) or len(data["walks"]) != 4):
        raise ValueError("expected both Day One round trips through the mine")
    # Only the initial teleport rounds to centimetres. Later walks start
    # where the previous one finished, including the turn after lever use.
    start = tuple(round(v, 2) for v in CHAMBER_SIDE)
    for i, walk in enumerate(data["walks"]):
        if (not isinstance(walk, dict) or walk.keys() != {"open", "positions"}
                or walk["open"] is not (i >= 2)):
            raise ValueError("expected two closed walks followed by two open walks")
        end = CHAMBER_SIDE if i % 2 else MINE_SIDE
        # Day One takes equally spaced steps, each at most 1.2 m.
        dx, dy, dz = (b - a for a, b in zip(start, end))
        count = math.ceil(math.hypot(dx, max(dy, 0), dz) / 1.2)
        points = walk["positions"]
        if not isinstance(points, list) or len(points) != count + 1:
            raise ValueError(f"expected the start and {count} movement packets on walk {i + 1}")
        for j, point in enumerate(points):
            expected = [a + (b - a) * j / count for a, b in zip(start, end)]
            if (not isinstance(point, list) or len(point) != 3
                    or not all(type(v) in (float, int) and math.isfinite(v) for v in point)
                    or math.dist(point, expected) > 0.001):
                raise ValueError(f"unexpected position {j} on walk {i + 1}")
        start = end
    return data["walks"]


def day_one(index, trace):
    walks = _read_walks(trace)
    shut, lowered = corridor(index)
    rows = []
    for i, walk in enumerate(walks):
        direction = "to_chamber" if i % 2 else "to_mine"
        opened = walk["open"]
        row = _walk(lowered if opened else shut, direction, walk["positions"], opened)
        rows.append(dict(row, open=opened, mesh=1 if opened else 0))
    return _report(rows)
