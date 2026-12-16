"""Validate the paired Day One walk against a Bot Kit crossing and the lab floor."""

from dataclasses import asdict
import json
import math


def unique_fields(pairs):
    record = dict(pairs)
    if len(record) != len(pairs):
        raise ValueError("duplicate JSON field")
    return record


def _read_plan(path):
    data = json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_fields)
    if (not isinstance(data, dict) or data.get("world_id") != 2173 or data.get("build") != 16042
            or data.get("command") != "crossing" or data.get("status") != "clear"
            or data.get("route") not in ("west", "east")):
        raise ValueError("expected a clear outbound Exo-Lab ramp plan")
    plan = data.get("waypoints")
    if not isinstance(plan, list) or len(plan) < 3:
        raise ValueError("missing crossing waypoints")
    for p in plan:
        if (not isinstance(p, list) or len(p) != 3
                or not all(type(v) in (float, int) and math.isfinite(v) for v in p)
                or abs(p[0]) > 42 or not -154 <= p[1] <= -138 or not -304 <= p[2] <= 0):
            raise ValueError("invalid crossing waypoint")
    x = -30 if data["route"] == "west" else 30
    if (math.dist(plan[0], (0, -147.93, -304)) > 0.001
            or math.dist(plan[-1], (0, -143.93, 0)) > 0.01
            or any(a[2] >= b[2] for a, b in zip(plan, plan[1:]))
            or not any(px == x and -172 <= z <= -95 for px, _, z in plan)):
        raise ValueError("expected the outbound entrance-to-pad plan via the named ramp")
    return data["route"], plan


def check_roundtrip(scene, plan_path, points):
    """Require a single ordered walk to the pad and back with every planned turn."""
    route, plan = _read_plan(plan_path)
    if not points or math.dist(points[0], plan[0]) > 0.001:
        raise ValueError("round trip did not start at the entrance")
    # Day One interpolates in XYZ, charging horizontal travel and upward
    # motion against the movement budget. The pad is visited only once.
    targets = plan[1:] + plan[-2::-1]
    index = 0
    start = points[0]
    for prev, point in zip(points, points[1:]):
        if index == len(targets):
            raise ValueError("movement after the return")
        end = targets[index]
        dx, dy, dz = (q - p for p, q in zip(prev, point))
        if (math.hypot(dx, max(dy, 0), dz) > 1.201
                or dz * (end[2] - start[2]) <= 0):
            raise ValueError("discontinuous or reversed Day One movement")
        if math.dist(point, end) <= 0.001:
            start = end
            index += 1
            continue
        # Measure perpendicular error in 3D, including near-vertical steps.
        line = [b - a for a, b in zip(start, end)]
        t = sum((p - a) * v for p, a, v in zip(point, start, line)) / sum(v * v for v in line)
        on_line = [a + t * v for a, v in zip(start, line)]
        if not 0 < t < 1 or math.dist(point, on_line) > 0.001:
            raise ValueError(f"Day One left the plan on leg {index}")
    if index != len(targets):
        raise ValueError("incomplete round trip")
    result = scene.check(points)
    return dict(route=route, walk="roundtrip", positions_sent=len(points) - 1,
                last_sent=points[-1], expected={"status": "clear"}, matched=result.status == "clear",
                **asdict(result))
