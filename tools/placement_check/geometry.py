"""Where a placed unit stands in the client's collision geometry: the floor under it, the props it is inside
and the nearest spot a player can stand on.

The scene of a box is read from the client archive with the readers of tools/traversal (terrain, every placed
prop's collision mesh, every sector of every placed building layout with its props). Nothing is extracted or
written. Triangle source ids: 0 terrain, below 0 a layout's sector (-uid), above 0 a prop.

A live event's decoration of a capital (docs/design/live-events.md, "The city plugs") is a rectangle of a separate
map, laid on a socket of the city: `Geometry.scene` adds it for the plug rows it is given.
"""

import collections
import functools
import math
import os
import sys
import tempfile

import numpy as np

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(TOOLS, 'traversal'), os.path.join(TOOLS, 'tbl_extractor')]

import ground  # noqa: E402
from placements import nearby  # noqa: E402
from tbl_extractor import TblExtractor  # noqa: E402
from walk import Scene  # noqa: E402
from world_geometry import WorldGeometry, _BAD_DATA, _nearby_mesh  # noqa: E402

# A unit's own floor is the highest upward surface at most STEP above its feet; HEAD is the headroom a standing
# spot needs; a surface is standable up to TREAD degrees; R is the radius of the triangles kept per unit.
STEP = 0.6
BURIED = 1.5      # a floor this close over a unit that has none under it: the unit is buried in it
HEAD = 1.8
TREAD = 45.0
R = 7.0
CELL = 32.0       # the client's map cell, which chunkBounds and the sockets' bounds count
GROUND, PROPS = 1, 16  # what a plug's flags take from it
PLUG_IDS = 1 << 62     # source ids of a plug's props and layouts, apart from the city's


class Unread:
    """A piece of a scene that could not be read, and the sphere it lies in (`radius` None: it may be anywhere)."""

    def __init__(self, name, why, center=None, radius=None):
        self.name, self.why, self.center, self.radius = name, why, center, radius

    def near(self, x, z, reach=R):
        """Whether it may be over, under or beside a unit at (x, z)."""
        return self.radius is None or math.hypot(x - self.center[0], z - self.center[2]) <= self.radius + reach


def plug_shift(plug, socket):
    """What to add to a place in the plug's map to get its place in the city, from the plug's World row and the
    city's WorldSocket row."""
    return np.array([(socket['bounds0'] - plug['chunkBounds00']) * CELL,
                     (socket['averageHeight'] - plug['plugAverageHeight']) / 8.0,
                     (socket['bounds1'] - plug['chunkBounds01']) * CELL])


def within(area, x, z):
    x0, z0, x1, z1 = area
    return (x0 <= x) & (x < x1) & (z0 <= z) & (z < z1)


class Geometry(WorldGeometry):
    """The client archive (build 16042), for scenes of any world."""

    def mapped(self, world_id):
        return bool(self.maps.tiles(world_id))

    @functools.lru_cache(maxsize=None)
    def rows(self, table):
        """{ID: row} of a client table, read from the archive."""
        with tempfile.NamedTemporaryFile(suffix='.tbl') as f:
            f.write(self._read('db/%s.tbl' % table))
            f.flush()
            return {r['ID']: r for r in TblExtractor(f.name).extract()}

    def scene(self, world_id, lower, upper, plugs=()):
        """The triangles of the box `lower`..`upper` of world `world_id`, the names of their sources, and what could
        not be read ([Unread]). Doors (several collision states, open and shut) are left out; any other model uses
        its first state. `plugs`: rows of designed_live_event_plugs.json whose decoration is up."""
        lower = np.asarray(lower, float)
        upper = np.asarray(upper, float)
        meshes, ids, names, bad = self._pieces(world_id, lower, upper)
        for n, plug in enumerate(plugs):
            x0, z0, x1, z1 = plug['area']
            if x0 > upper[0] or x1 < lower[0] or z0 > upper[2] or z1 < lower[2]:
                continue
            shift = plug_shift(self.rows('world')[plug['plug_id']], self.rows('worldsocket')[plug['socket_id']])
            area = (x0 - shift[0], z0 - shift[2], x1 - shift[0], z1 - shift[2])
            more, more_ids, more_names, more_bad = self._pieces(plug['plug_id'], lower - shift, upper - shift, area)
            if plug['flags'] & GROUND:
                # its ground in place of the city's
                for i, mesh in enumerate(meshes):
                    if ids[i][0] == 0:
                        mid = mesh.mean(axis=1)
                        meshes[i] = mesh[~within(plug['area'], mid[:, 0], mid[:, 2])]
                        ids[i] = ids[i][:len(meshes[i])]
                meshes, ids = [m for m in meshes if len(m)], [i for i in ids if len(i)]
            fresh = {}
            for mesh, src in zip(more, more_ids):
                uid = int(src[0])
                if uid == 0 and not plug['flags'] & GROUND or uid != 0 and not plug['flags'] & PROPS:
                    continue
                if uid != 0:
                    # (The two maps number their props apart.)
                    known = fresh.setdefault(uid, (PLUG_IDS + (n << 40) + len(fresh)) * (1 if uid > 0 else -1))
                    names[known], uid = more_names.get(uid, '?'), known
                meshes.append(mesh + shift)
                ids.append(np.full(len(mesh), uid, dtype=np.int64))
            for u in more_bad:
                bad.append(Unread(u.name, u.why, None if u.center is None else u.center + shift, u.radius))
        if not meshes:
            return None, names, bad
        return Scene(np.concatenate(meshes), np.concatenate(ids), lower, upper), names, bad

    def _pieces(self, world_id, lower, upper, area=None):
        """([mesh], [source ids], {source id: name}, [Unread]) of a box of one map. `area`: only what stands in that
        rectangle (the map of the plugs holds many, side by side)."""
        meshes, ids, names, bad = [], [], {}, []

        def add(mesh, src):
            if len(mesh):
                meshes.append(mesh)
                ids.append(np.full(len(mesh), src, dtype=np.int64))

        def unread(name, error):
            bad.append(Unread(name, str(error), getattr(error, 'center', None), getattr(error, 'radius', None)))

        props = set()
        for (x, z), path in self.maps.tiles(world_id).items():
            x0, z0 = (x - 64) * 512, (z - 64) * 512
            if x0 > upper[0] or x0 + 512 < lower[0] or z0 > upper[2] or z0 + 512 < lower[2]:
                continue
            data = self._asset(path)
            ground_faces = ground.faces(data, x, z, lower, upper)
            if area is not None and len(ground_faces):
                mid = ground_faces.mean(axis=1)
                ground_faces = ground_faces[within(area, mid[:, 0], mid[:, 2])]
            add(ground_faces, 0)
            try:
                props.update(p for p in nearby(data, lower, upper)
                             if area is None or within(area, p.transforms[-1][1][0], p.transforms[-1][1][2]))
            except _BAD_DATA as e:
                unread(path, e)

        def model(uid, name, transforms):
            names[uid] = name
            try:
                states = self._asset(name)
                if len(states) == 1 or 'door' not in name:
                    add(_nearby_mesh(states[0], transforms, lower, upper), uid)
            except _BAD_DATA as e:
                unread(name, e)

        for p in sorted(props, key=lambda p: (p.uid, p.path, p.transforms)):
            try:
                if p.path.endswith('.m3'):
                    model(p.uid, p.path, p.transforms)
                    continue
                sectors, dressing = self._resolve(p.path, p.dressing)
                for sp in sectors:
                    names[-p.uid] = p.path
                    sector, = self._asset(sp)
                    add(_nearby_mesh(sector, p.transforms, lower, upper), -p.uid)
                for uid, name, scale, pos, quat in dressing:
                    model((uid << 32) | p.uid, name, ((scale, pos, quat), *p.transforms))
            except _BAD_DATA as e:
                unread(p.path, e)
        return meshes, ids, names, bad


def _bary(F, x, z):
    """Which faces of F (n, 3, 3) contain (x, z) seen from above, and their height there."""
    a, b, c = F[:, 0], F[:, 1], F[:, 2]
    d = (b[:, 2] - c[:, 2]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 2] - c[:, 2])
    ok = np.abs(d) > 1e-12
    d = np.where(ok, d, 1)
    l1 = ((b[:, 2] - c[:, 2]) * (x - c[:, 0]) + (c[:, 0] - b[:, 0]) * (z - c[:, 2])) / d
    l2 = ((c[:, 2] - a[:, 2]) * (x - c[:, 0]) + (a[:, 0] - c[:, 0]) * (z - c[:, 2])) / d
    l3 = 1 - l1 - l2
    e = -1e-7
    return ok & (l1 >= e) & (l2 >= e) & (l3 >= e), l1 * a[:, 1] + l2 * b[:, 1] + l3 * c[:, 1]


def _distance(p, F):
    """The distance from point p to each triangle of F."""
    a, b, c = F[:, 0], F[:, 1], F[:, 2]
    ab, ac = b - a, c - a
    n = np.cross(ab, ac)
    nn = np.maximum((n * n).sum(1), 1e-18)
    t = ((p - a) * n).sum(1) / nn
    q = p - n * t[:, None]
    # barycentric coordinates of the projection
    v0, v1, v2 = ab, ac, q - a
    d00, d01, d11 = (v0 * v0).sum(1), (v0 * v1).sum(1), (v1 * v1).sum(1)
    d20, d21 = (v2 * v0).sum(1), (v2 * v1).sum(1)
    den = np.maximum(d00 * d11 - d01 * d01, 1e-18)
    v = (d11 * d20 - d01 * d21) / den
    w = (d00 * d21 - d01 * d20) / den
    inside = (v >= 0) & (w >= 0) & (v + w <= 1)

    def seg(a, b):
        s = np.clip(((p - a) * (b - a)).sum(1) / np.maximum(((b - a) ** 2).sum(1), 1e-18), 0, 1)
        return np.linalg.norm(a + (b - a) * s[:, None] - p, axis=1)

    plane = np.where(inside, np.linalg.norm(q - p, axis=1), np.inf)
    return np.min([plane, seg(a, b), seg(b, c), seg(c, a)], axis=0)


class Patch:
    """The triangles near one unit."""

    def __init__(self, faces, ids, names):
        self.F, self.ids, self.names = faces, ids, names
        n = np.cross(faces[:, 1] - faces[:, 0], faces[:, 2] - faces[:, 0])
        length = np.linalg.norm(n, axis=1) + 1e-12
        self.up = n[:, 1] > 0
        self.tread = n[:, 1] >= length * math.cos(math.radians(TREAD)) - 1e-9
        self.lo, self.hi = faces.min(1), faces.max(1)

    def column(self, x, z):
        """The faces over or under (x, z), and their heights there."""
        k = np.flatnonzero((self.lo[:, 0] <= x) & (self.hi[:, 0] >= x) & (self.lo[:, 2] <= z) & (self.hi[:, 2] >= z))
        if not len(k):
            return k, np.empty(0)
        m, y = _bary(self.F[k], x, z)
        return k[m], y[m]

    def inside(self, k, y, at):
        """The props (and their height) inside which the point at height `at` lies: a ray straight up and a
        ray straight down both cross the prop's surface an odd number of times. One ray alone is fooled by a
        prop with doubled or inner faces (an odd count above a unit standing far below a platform); two odd
        counts also put the point between faces of the prop above and below it, within its bounds."""
        props = self.ids[k] > 0
        if not (props & (y > at)).any():
            return []

        def crossings(sel):
            # a ray through a shared edge or corner meets each triangle there: count each crossing height once
            return collections.Counter(i for i, _ in {(int(i), round(float(h), 4))
                                                      for i, h in zip(self.ids[k][sel], y[sel])})
        up, down = crossings(props & (y > at)), crossings(props & (y < at))
        out = []
        for i, n in up.items():
            if n % 2 and down.get(i, 0) % 2:
                ys = self.F[self.ids == i][:, :, 1]
                out.append((i, float(ys.max() - ys.min())))
        return out

    def headroom(self, y, at):
        above = y[y > at + 0.03]
        return float(above.min() - at) if len(above) else 99.0

    def name(self, i):
        return (self.names.get(i) or '?').split('/')[-1]


def look(patch, pos):
    """What is under and around a unit at `pos`: floor (or None), the floor's source, the props it is inside
    [(name, height)], the distance to the nearest prop surface. `terrain_above`: the lowest terrain over it."""
    x, y, z = pos
    k, hy = patch.column(x, z)
    below = patch.up[k] & (hy <= y + STEP)
    out = {'floor': None, 'floor_source': None, 'above': None}
    if below.any():
        j = int(np.argmax(np.where(below, hy, -1e9)))
        out['floor'] = float(hy[j])
        out['floor_source'] = int(patch.ids[k][j])
    else:
        # no floor under it: a surface a player could stand on just over its head means it is buried in it
        over = patch.up[k] & (hy > y + STEP) & (hy <= y + BURIED)
        if over.any():
            out['above'] = float(hy[over].min())
    terrain = patch.up[k] & (patch.ids[k] == 0) & (hy > y + STEP)
    out['terrain_above'] = float(hy[terrain].min()) if terrain.any() else None
    out['inside'] = [(patch.name(i), h) for i, h in patch.inside(k, hy, y + 0.05)]
    near = np.flatnonzero((patch.ids > 0) & (patch.lo[:, 0] <= x + 3) & (patch.hi[:, 0] >= x - 3)
                          & (patch.lo[:, 2] <= z + 3) & (patch.hi[:, 2] >= z - 3)
                          & (patch.lo[:, 1] <= y + 3) & (patch.hi[:, 1] >= y - 3))
    out['near_prop'] = float(_distance(np.array(pos, float), patch.F[near]).min()) if len(near) else None
    return out


def spots(patch, pos, radius=6.0, step=0.5):
    """Free standing spots within `radius` (seen from above) of `pos`, nearest first: [(distance, x, y, z)].
    A spot is a surface of at most TREAD degrees, not inside a prop, with HEAD of headroom."""
    x0, y0, z0 = pos
    out = []
    n = int(radius / step)
    for i in range(-n, n + 1):
        for j in range(-n, n + 1):
            if i * i + j * j > n * n:
                continue
            px, pz = x0 + i * step, z0 + j * step
            k, hy = patch.column(px, pz)
            for t in np.flatnonzero(patch.up[k] & patch.tread[k]):
                sy = float(hy[t])
                if abs(sy - y0) > 12 or patch.inside(k, hy, sy + 0.05) or patch.headroom(hy, sy) < HEAD:
                    continue
                out.append((math.dist((px, sy, pz), (x0, y0, z0)), px, sy, pz))
    return sorted(out)
