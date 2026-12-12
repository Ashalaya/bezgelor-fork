"""Offline, static walking checks. World axes are XYZ with Y up. Units are metres."""

from dataclasses import dataclass
import math

import numpy as np

from sweep import STEP_EPS, hits


@dataclass(frozen=True)
class Body:
    radius: float = 0.5
    step: float = 0.60
    height: float = 2.0
    slope: float = 45.0

    def __post_init__(self):
        if not (1e-8 < self.radius < math.inf and 0 <= self.step < self.height - 2 * STEP_EPS < math.inf
                and 0 <= self.slope < 90):
            raise ValueError("invalid walking dimensions or slope")


@dataclass(frozen=True)
class Result:
    status: str
    reason: str
    leg: int  # zero-based waypoint pair
    position: tuple[float, float, float]
    # One contact in the first failing sample interval, not exact impact order.
    source: int | None = None  # positive prop id, negative sector id


# Sample support every 10 cm. Check the swept body continuously between samples.
_SPACING = 0.1


class Scene:
    """A bounded static mesh. Only triangles with upward winding can support feet."""

    def __init__(self, triangles, sources, lower, upper):
        self.lower = np.asarray(lower, dtype=float)
        self.upper = np.asarray(upper, dtype=float)
        if (self.lower.shape != (3,) or self.upper.shape != (3,)
                or not np.isfinite([self.lower, self.upper]).all()
                or not (self.lower < self.upper).all()):
            raise ValueError("invalid coverage bounds")
        faces = np.asarray(triangles, dtype=float)
        ids = np.asarray(sources, dtype=np.int64)
        if faces.shape != (ids.size, 3, 3) or ids.ndim != 1 or not np.isfinite(faces).all():
            raise ValueError("expected finite triangle coordinates and one id per triangle")
        low, high = faces.min(axis=1), faces.max(axis=1)
        keep = ((low <= self.upper) & (high >= self.lower)).all(axis=1)
        self.low, self.high = low[keep], high[keep]
        self.faces, self.ids = faces[keep], ids[keep]
        self.tiles = {}

    def _near(self, key):
        # Cache all triangles touching this 4 m horizontal tile, including the
        # footprint of the body and the possible next support sample.
        if key not in self.tiles:
            ix, iz, radius = key
            corner = np.array([ix, iz]) * 4
            margin = radius + _SPACING
            self.tiles[key] = np.flatnonzero(
                ((self.high[:, ::2] >= corner - margin)
                 & (self.low[:, ::2] <= corner + 4 + margin)).all(axis=1)
            )
        return self.tiles[key]

    def _support(self, xz, near, body):
        # Vertical rays against the triangles' XZ projections. Preserve multiple
        # floors in each column so a walkway can lie above another route.
        a, b, c = self.faces[near].transpose(1, 0, 2)
        ab, ac = b - a, c - a
        normals = np.cross(ab, ac)
        length = np.linalg.norm(normals, axis=1)
        threshold = math.cos(math.radians(body.slope)) - 1e-12
        valid = (normals[:, 1] > 0) & (normals[:, 1] >= length * threshold)
        faces = near[valid]
        d = xz[:, None, :] - a[valid, ::2]
        denom = normals[valid, 1]
        u = (d[:, :, 1] * ac[valid, 0] - d[:, :, 0] * ac[valid, 2]) / denom
        v = (d[:, :, 0] * ab[valid, 2] - d[:, :, 1] * ab[valid, 0]) / denom
        row, col = np.nonzero((u >= -1e-9) & (v >= -1e-9) & (u + v <= 1 + 1e-9))
        y = a[valid, 1][col] + u[row, col] * ab[valid, 1][col] + v[row, col] * ac[valid, 1][col]
        columns = [[] for _ in xz]
        for i, h, f in zip(row, y, faces[col]):
            if self.lower[1] <= h <= self.upper[1]:
                columns[i].append((float(h), int(self.ids[f])))
        return columns

    def _obstruction(self, positions, near, body):
        # Broad phase before pairing faces with motions. Include a stationary
        # check at the beginning, even if the next sample has no support.
        starts = np.vstack([positions[:1], positions[:-1]])
        low = np.minimum(starts, positions) + [-body.radius, body.step, -body.radius]
        high = np.maximum(starts, positions) + [body.radius, body.height, body.radius]
        row, col = np.nonzero(((self.low[near] <= high[:, None, :])
                              & (self.high[near] >= low[:, None, :])).all(axis=2))
        blocked = hits(self.faces[near[col]], starts[row], positions[row],
                       body.radius, body.step, body.height)
        failures = np.flatnonzero(blocked)
        if failures.size:
            i = failures[0]
            return row[i], int(self.ids[near[col[i]]])
        return None

    def check(self, waypoints, body=Body(), *, start_y=None):
        """Check an XYZ walking trace, or project an XZ plan from start_y.

        Follow the highest reachable supporting floor from the initial height.
        For a trace, also sweep the heights as supplied. Interpolating the feet
        through a step must never grant extra headroom or lift them over a wall.
        An unknown result, including missing floor data, is never a pass.
        """
        points = np.asarray(waypoints, dtype=float)
        plan = start_y is not None
        if (points.ndim != 2 or len(points) < 2 or points.shape[1] != (2 if plan else 3)
                or not np.isfinite(points).all() or (plan and not math.isfinite(start_y))):
            raise ValueError("expected at least two finite waypoints of the requested dimension")
        if plan:
            points = np.insert(points, 1, start_y, axis=1)
        floor = points[0, 1]
        previous = previous_ground = None
        lower = self.lower + [body.radius, 0, body.radius]
        upper = self.upper - [body.radius, body.height, body.radius]
        for leg, (a, b) in enumerate(zip(points, points[1:])):
            # Reject unsupported coordinates before allocating intermediate samples.
            for endpoint in (a, b):
                if (endpoint < lower).any() or (endpoint > upper).any():
                    return Result("unknown", "outside coverage", leg, tuple(endpoint.tolist()))
            count = max(1, math.ceil(math.dist(a, b) / _SPACING))
            samples = np.linspace(a, b, count + 1)[int(leg > 0):]
            tiles = np.floor(samples[:, ::2] / 4).astype(int)
            cuts = np.flatnonzero((tiles[1:] != tiles[:-1]).any(axis=1)) + 1
            for chunk in np.split(samples, cuts):
                near = self._near((*np.floor(chunk[0, ::2] / 4).astype(int), body.radius))
                columns = self._support(chunk[:, ::2], near, body)
                ground = chunk if plan else chunk.copy()
                problem = None
                for i, (p, column) in enumerate(zip(chunk, columns)):
                    if not column:
                        if plan:
                            p[1] = floor
                        problem = Result("unknown", "no walkable surface", leg, tuple(p.tolist()))
                        break
                    reachable = [hit for hit in column if abs(hit[0] - floor) <= body.step + STEP_EPS]
                    if not reachable:
                        y, source = min(column, key=lambda hit: abs(hit[0] - floor))
                        problem = Result("blocked", "step", leg, (float(p[0]), y, float(p[2])), source)
                        break
                    y, source = max(reachable)
                    ground[i, 1] = y
                    if not plan and abs(p[1] - y) > body.step + STEP_EPS:
                        problem = Result("blocked", "trace off floor", leg, tuple(p.tolist()), source)
                        break
                    if y > upper[1]:
                        problem = Result("unknown", "outside coverage", leg, tuple(ground[i].tolist()))
                        break
                    floor = y
                size = i if problem else len(chunk)
                if size:
                    # Include the segment straddling a tile boundary.
                    paths = [(previous_ground, ground[:size])]
                    if not plan:
                        paths.append((previous, chunk[:size]))
                    earliest = None
                    for start, path in paths:
                        segment = np.vstack([start, path]) if start is not None else path
                        crossing = self._obstruction(segment, near, body)
                        if crossing and (earliest is None or crossing[0] < earliest[0]):
                            j, source = crossing
                            earliest = j, Result("blocked", "body", leg, tuple(segment[j].tolist()), source)
                    if earliest:
                        return earliest[1]
                    previous, previous_ground = chunk[size - 1], ground[size - 1]
                if problem:
                    return problem
        return Result("clear", "static geometry", leg, tuple(previous.tolist()))
