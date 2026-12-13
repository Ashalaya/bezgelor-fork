"""Replay two offline Bot Kit walks against the observed settled door sequence."""

from dataclasses import asdict

from botkit_walk import simulate
from door_check import EXPECTED_STATES, IDENTITY, MESH, PROP_ID, read_states
from mine import CHAMBER_SIDE, MINE_SIDE, corridor
from walk import Body


def compare(index, trace):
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
            # Checking both directions also checks both endpoints for overlap.
            start = scene.check([points[0], points[0]])
            result = scene.check(points)
            matches_walk = (result.status == "clear" if expected == 4 else
                            (result.status, result.reason, result.source) == ("blocked", "body", PROP_ID))
            rows.append(dict(direction=direction, stand_state=state, expected_state=expected,
                             mesh=MESH[state], start_status=start.status, positions_sent=len(points) - 1,
                             matched=state == expected and start.status == "clear" and matches_walk,
                             **asdict(result)))
    status = "matched" if all(r["matched"] for r in rows) else "mismatch"
    if any("unknown" in (r["status"], r["start_status"]) for r in rows):
        status = "unknown"
    return dict(status=status, checks=rows, body=asdict(Body()),
                mine_side=MINE_SIDE, chamber_side=CHAMBER_SIDE)
