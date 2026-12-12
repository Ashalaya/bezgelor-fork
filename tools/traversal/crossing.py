"""Plan a walk over the measured upper lab and replay the resulting Bot Kit positions."""

from dataclasses import asdict

import numpy as np

from walk import Body

ENTRANCE, PAD = (0, -304), (0, 0)
ENTRY_SIDE, PAD_SIDE = (0, -215), (0, -50)
START_HEIGHTS = {ENTRY_SIDE: -152.12, PAD_SIDE: -147.69, ENTRANCE: -147.93, PAD: -143.93}


def passage(side):
    """Hand-selected XZ plans between the entrance and pad approaches."""
    if side == "center":
        return [ENTRY_SIDE, PAD_SIDE]
    x = {"west": -30, "east": 30}[side]
    return [ENTRY_SIDE, (x, -172), (x, -137), (x, -127), (x, -95), PAD_SIDE]


def simplify(samples, tolerance=0.1):
    """Douglas-Peucker in XYZ, retaining the endpoints and large height changes."""
    points = np.asarray(samples, dtype=float)
    last = len(points) - 1
    keep = [0, last]
    stack = [(0, last)]
    while stack:
        i, j = stack.pop()
        if j <= i + 1:
            continue
        line = points[j] - points[i]
        delta = points[i + 1:j] - points[i]
        length_sq = line @ line
        if length_sq:
            fraction = np.clip((delta @ line) / length_sq, 0, 1)
            delta = delta - fraction[:, None] * line
        distance = np.linalg.norm(delta, axis=1)
        farthest = int(distance.argmax())
        if distance[farthest] > tolerance:
            k = i + 1 + farthest
            keep.append(k)
            stack.extend([(i, k), (k, j)])
    return points[sorted(keep)].tolist()


def crossing(scene, world_id, via="auto", reverse=False):
    """Choose the first candidate whose plan and emitted walk both clear the lab."""
    attempts = []
    routes = ("center", "west", "east") if via == "auto" else (via,)
    for route in routes:
        plan = [ENTRANCE, *passage(route), PAD]
        if reverse:
            plan.reverse()
        result, samples = scene.project(plan, start_y=START_HEIGHTS[plan[0]])
        if result.status != "clear":
            attempts.append(dict(route=route, stage="plan", **asdict(result)))
            continue
        if abs(result.position[1] - START_HEIGHTS[plan[-1]]) > Body.step:
            attempts.append(dict(route=route, stage="plan", status="unknown",
                                 reason="unexpected destination floor", position=result.position))
            continue

        # Simplification may cut a corner. Check the actual interpolated,
        # float32-encoded movement before ever returning waypoints.
        from botkit_walk import simulate

        waypoints = simplify(samples)
        trace = simulate(world_id, waypoints[0], waypoints[1:])
        result = scene.check(trace)
        attempts.append(dict(route=route, stage="replay", **asdict(result)))
        if result.status == "clear":
            return dict(status="clear", route=route, attempts=attempts, waypoints=waypoints,
                        positions_sent=len(trace) - 1, last_sent=trace[-1])

    status = "unknown" if any(a["status"] == "unknown" for a in attempts) else "blocked"
    return dict(status=status, route=None if via == "auto" else via, attempts=attempts)
