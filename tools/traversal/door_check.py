"""Compare a scripted door sequence to the two settled collision meshes."""

from dataclasses import asdict
import json
import numpy as np

from explorer_door import PROP_ID, load_states
from roundtrip import unique_fields
from sweep import hits
from walk import Body

# The standing points come from the two lever tests in final_showdown_test.exs.
STANDING_POINTS = [[3937.5, -1044.9, -3840.0], [3915.0, -1044.0, -3852.0]]
IDENTITY = {"world_id": 51, "build": 16042, "quest_id": 3930, "creature_id": 17462,
            "active_prop_id": PROP_ID}
# ServerEntityStandState.State0/State1. The geometry mapping is derived for
# this one prop. No movement during opening or closing is modeled.
MESH = {3: 0, 4: 1}
EXPECTED_STATES = (3, 4, 3)


def contact(faces, start, end, body):
    def positions(p):
        return np.broadcast_to(np.asarray(p, dtype=float), (len(faces), 3))

    return bool(hits(faces, positions(start), positions(end),
                     body.radius, body.step, body.height).any())


def read_states(trace):
    data = json.loads(trace.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_fields)
    if (not isinstance(data, dict) or data.keys() != IDENTITY.keys() | {"stand_states", "positions"}
            or any(data[k] != value for k, value in IDENTITY.items())
            or data["positions"] != STANDING_POINTS):
        raise ValueError("expected the Explorer Door trace and both lever test points")
    states = data["stand_states"]
    if (not isinstance(states, list) or len(states) != 3
            or any(type(state) is not int or state not in MESH for state in states)):
        raise ValueError("expected three known stand states")
    return states


def compare(index, trace):
    states = read_states(trace)
    meshes = load_states(index)
    body = Body()
    a, b = STANDING_POINTS
    rows = []
    for state, expected in zip(states, EXPECTED_STATES):
        faces = meshes[MESH[state]]
        hit = contact(faces, a, b, body)
        endpoints = [contact(faces, p, p, body) for p in (a, b)]
        rows.append(dict(stand_state=state, expected_state=expected, mesh=MESH[state],
                         door_contact=hit, endpoint_contacts=endpoints,
                         matched=state == expected and hit == (expected == 3) and not any(endpoints)))
    status = "matched" if all(r["matched"] for r in rows) else "mismatch"
    return dict(status=status, checks=rows, positions=STANDING_POINTS, body=asdict(body))
