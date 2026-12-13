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

    @property
    def min_up(self):
        # Include the boundary even when the cosine rounds upward.
        return math.cos(math.radians(self.slope)) - 1e-12


@dataclass(frozen=True)
class Result:
    status: str
    reason: str
    leg: int | None  # zero-based pair, absent for a scene-wide failure
    position: tuple[float, float, float] | None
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
        valid = normals[:, 1] > 0
        stable = normals[valid, 1] >= length[valid] * body.min_up
        faces = near[valid]
        d = xz[:, None, :] - a[valid, ::2]
        denom = normals[valid, 1]
        u = (d[:, :, 1] * ac[valid, 0] - d[:, :, 0] * ac[valid, 2]) / denom
        v = (d[:, :, 0] * ab[valid, 2] - d[:, :, 1] * ab[valid, 0]) / denom
        row, col = np.nonzero((u >= -1e-9) & (v >= -1e-9) & (u + v <= 1 + 1e-9))
        y = a[valid, 1][col] + u[row, col] * ab[valid, 1][col] + v[row, col] * ac[valid, 1][col]
        columns = [[] for _ in xz]
        for i, h, f, tread in zip(row, y, faces[col], stable[col]):
            if self.lower[1] <= h <= self.upper[1]:
                columns[i].append((float(h), int(self.ids[f]), bool(tread)))
        return columns

    def _over_step(self, p, a, b, y, near, body):
        # A straight line between sparse samples can run above a descending
        # edge. Only interpolated points can borrow support, within the foot
        # radius along this same segment. Both body sweeps still apply.
        if p[1] <= y or np.array_equal(p, a) or np.array_equal(p, b):
            return False
        for end in (a, b):
            delta = end[::2] - p[::2]
            distance = np.linalg.norm(delta)
            if distance == 0:
                continue
            reach = min(distance, body.radius)
            count = math.ceil(reach / _SPACING)
            offsets = np.linspace(0, reach / distance, count + 1)[1:]
            probes = p[::2] + offsets[:, None] * delta
            for column in self._support(probes, near, body):
                if any(tread and max(abs(h - y), abs(p[1] - h)) <= body.step + STEP_EPS
                       for h, _, tread in column):
                    return True
        return False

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
        # Bevel the lower corners against rising ground. At step height the
        # center must clear the ramp plane. A radius higher the entire square
        # must clear it. This separating plane works for the whole interval
        # because both ends move linearly. Keep the full box for walls,
        # ceilings, flat platforms and faces too steep to be normal treads.
        if blocked.any() and body.height >= body.step + body.radius:
            contacts = np.flatnonzero(blocked)
            a, b, c = self.faces[near[col[contacts]]].transpose(1, 0, 2)
            normal = np.cross(b - a, c - a)
            up = normal[:, 1]
            side = np.abs(normal[:, ::2]).sum(axis=1)
            ramp = (side > 0) & (up > 0) & (up >= np.linalg.norm(normal, axis=1) * body.min_up)
            margin = body.radius * np.maximum(0, side - up) - (body.step + STEP_EPS) * up
            for path in (starts, positions):
                ramp &= np.einsum("ij,ij->i", path[row[contacts]] - a, normal) >= margin
            blocked[contacts[ramp]] = False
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
        return self._check(waypoints, body, start_y, None)

    def project(self, waypoints, *, start_y, body=Body()):
        """Return the plan verdict and its full sampled XYZ path, only on success."""
        if start_y is None:
            raise ValueError("ground projection requires a starting height")
        samples = []
        result = self._check(waypoints, body, start_y, samples)
        return result, samples if result.status == "clear" else []

    def _check(self, waypoints, body, start_y, projected):
        points = np.asarray(waypoints, dtype=float)
        plan = start_y is not None
        if (points.ndim != 2 or len(points) < 2 or points.shape[1] != (2 if plan else 3)
                or not np.isfinite(points).all() or (plan and not math.isfinite(start_y))):
            raise ValueError("expected at least two finite waypoints of the requested dimension")
        if plan:
            points = np.insert(points, 1, start_y, axis=1)
        floor = points[0, 1]
        last_xz = bevel = None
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
                size = 0
                for i, (p, column) in enumerate(zip(chunk, columns)):
                    if not column:
                        if plan:
                            p[1] = floor
                        problem = Result("unknown", "no walkable surface", leg, tuple(p.tolist()))
                        break
                    reachable = [hit for hit in column if abs(hit[0] - floor) <= body.step + STEP_EPS]
                    if not reachable:
                        y, source, _ = min(column, key=lambda hit: abs(hit[0] - floor))
                        problem = Result("blocked", "step", leg, (float(p[0]), y, float(p[2])), source)
                        break
                    treads = [hit for hit in reachable if hit[2]]
                    y, source, stable = max(treads or reachable)
                    ground[i, 1] = y
                    # A short bevel must connect two stable treads within a
                    # single step. Keep the whole span across tiles and legs.
                    if not stable and bevel is None:
                        if last_xz is None:
                            problem = Result("unknown", "no walkable surface", leg, tuple(ground[i].tolist()))
                            break
                        bevel = (floor, floor, 0.)
                    if bevel is not None:
                        low, high, run = bevel
                        run += math.dist(p[::2], last_xz)
                        low, high = min(low, y), max(high, y)
                        if high - low > body.step + STEP_EPS or run > 2 * body.radius + STEP_EPS:
                            problem = Result("blocked", "steep surface", leg, tuple(ground[i].tolist()), source)
                            break
                        bevel = None if stable else (low, high, run)
                    last_xz = p[::2]
                    if y > upper[1]:
                        problem = Result("unknown", "outside coverage", leg, tuple(ground[i].tolist()))
                        break
                    # Sweep through the first off-floor sample too. A body
                    # collision may have happened earlier in this interval.
                    size = i + 1
                    if (not plan and abs(p[1] - y) > body.step + STEP_EPS
                            and not self._over_step(p, a, b, y, near, body)):
                        problem = Result("blocked", "trace off floor", leg, tuple(p.tolist()), source)
                        break
                    floor = y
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
                    if projected is not None:
                        projected.extend(ground[:size].tolist())
                    previous, previous_ground = chunk[size - 1], ground[size - 1]
                if problem:
                    return problem
        if bevel is not None:
            return Result("unknown", "no walkable surface", leg, tuple(previous.tolist()))
        return Result("clear", "static geometry", leg, tuple(previous.tolist()))
