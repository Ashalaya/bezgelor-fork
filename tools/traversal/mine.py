"""Build 16042 First Strike Mine geometry for one straight crossing in world 51."""

import hashlib
import lzma
import math
import struct
from contextlib import closing

import numpy as np

import explorer_door as door
from exolab import _place, _placements, _prop, _sector, unpack
from walk import Body, Result, Scene

MINE_SIDE = (3937.5, -1045.16652311826, -3844.5)
CHAMBER_SIDE = (3920.0, -1044.8781627165909, -3850.0)
_LAYOUT = 318454
_MINE = "art/structure/model/dungeon_kits/jaggedrockmine_kit/str_jaggedrockmine_custom_001"
_LINE_EPS = 0.01  # Include the rounding of Bot Kit XYZ positions.
_LOWER, _UPPER = (3919, -1046, -3851), (3938.5, -1042, -3843.5)
# The build 16042 tile survey checked all 39 sectors and all states of the
# 606 distinct models from the area and its eight dressings. Only interior1,
# interior2, static props of dressing 1 on layout 318454 and the door reach
# the crossing. Bind those exclusions to the entire placement inventory.
_INVENTORY = "c831e48764b920720267a1d6432e70b402bd75b3a3b2eb57b7d39da240bd8c85"


def _records(data):
    # The area's pORP payload counts name offsets from its start.
    header, stride = 4, 0x68
    count, = struct.unpack_from("<I", data)
    base = header + count * stride
    if not count or base > len(data):
        raise ValueError("invalid mine placement table")
    for rec in range(header, base, stride):
        uid, dressing = struct.unpack_from("<II", data, rec + 0x5C)
        name, = struct.unpack_from("<I", data, rec + 0x14)
        scale, *values = struct.unpack_from("<8f", data, rec + 0x1C)
        xyz, quat = values[4:], values[:4]
        end = name
        while end + 1 < len(data) and data[end:end + 2] != b"\0\0":
            end += 2
        if name < base or name == end or end + 1 >= len(data):
            raise ValueError("invalid mine prop name")
        path = data[name:end].decode("utf-16le").replace("\\", "/").lower()
        yield uid, path, (scale, xyz, quat), dressing


def _inventory(entries, read):
    table, = door._prop_tables(read(door.AREA))
    files = {door.AREA}
    roots = set()
    mine = None
    for uid, path, transform, dressing in _records(table):
        if path.endswith(".m3"):
            files.add(path)
        elif path.endswith(".i3"):
            roots.add(path[:-3])
        elif path.endswith(".dgn"):
            # All eight structures in this tile use one of these two suffixes.
            roots.add(path.rsplit("_str_", 1)[0].split("_sancom")[0])
            layout = f"{path[:-4]}.{dressing}.dgn"
            files.add(layout)
            props = list(_placements(read(layout), dressing))
            files.update(model for _, model, *_ in props)
            if uid == _LAYOUT:
                mine = transform, props
        else:
            raise ValueError("unsupported mine area placement")
    files.update(path for path in entries if path.endswith(".i3") and path.partition(".sector_")[0] in roots)
    digest = hashlib.sha256()
    for path in sorted(files):
        digest.update(path.encode() + b"\0" + entries[path].sha1)
    if mine is None or digest.hexdigest() != _INVENTORY:
        raise ValueError("missing or changed First Strike Mine geometry")
    return mine


def _distance(xz):
    a = np.asarray(MINE_SIDE[::2])
    delta = np.asarray(CHAMBER_SIDE[::2]) - a
    t = np.clip((xz - a) @ delta / (delta @ delta), 0, 1)
    return np.linalg.norm(xz - a - t[..., None] * delta, axis=-1)


class _Corridor(Scene):
    def _check(self, waypoints, body, start_y, projected):
        points = np.asarray(waypoints, dtype=float)
        width = 3 if start_y is None else 2
        if points.ndim == 2 and points.shape[1] == width and len(points) >= 2 and np.isfinite(points).all():
            off = np.flatnonzero(_distance(points[:, [0, -1]]) > _LINE_EPS)
            if body != Body() or off.size:
                i = int(off[0]) if off.size else 0
                p = points[i]
                y = p[1] if len(p) == 3 else start_y
                return Result("unknown", "outside mine crossing", max(0, i - 1), (p[0], y, p[-1]))
        return super()._check(points, body, start_y, projected)


def _placed(faces, transform, layout):
    scale, pos, quat = transform
    if not np.isfinite((scale, *pos, *quat)).all() or scale <= 0:
        raise ValueError("invalid mine prop transform")
    norm2 = np.dot(quat, quat)
    if abs(norm2 - 1) <= 0.001:
        return _place(_place(faces, *transform), *layout)
    # A non-unit quaternion has uncertain semantics. A normalized rotation
    # preserves length. The raw rotation matrix equals (1-n²)I + n²R for
    # unit rotation R, so its norm is at most |1-n²| + n². Bound both cases
    # and exclude the prop only if even the square body's corners miss it.
    origin = _place(np.asarray(pos), *layout)
    radius = scale * np.linalg.norm(faces, axis=2).max() * (abs(1 - norm2) + norm2)
    outer_scale, _, outer_quat = layout
    outer_norm2 = np.dot(outer_quat, outer_quat)
    radius *= outer_scale * (abs(1 - outer_norm2) + outer_norm2)
    if _distance(origin[::2]) <= radius + math.sqrt(2) * Body.radius + _LINE_EPS:
        raise ValueError("uncertain mine prop rotation on crossing")
    return None


def _scenes(entries, read):
    layout, props = _inventory(entries, read)
    meshes, sources = [], []

    def add(uid, faces):
        # Keep whole meshes until Scene clips their individual triangles.
        # Discard distant meshes before making two copies of the corridor.
        if (faces.max(axis=(0, 1)) < _LOWER).any() or (faces.min(axis=(0, 1)) > _UPPER).any():
            return
        meshes.append(faces)
        sources.append(np.full(len(faces), uid))

    for i in (1, 2):
        add(-i, _place(_sector(read(f"{_MINE}.sector_interior{i}.i3")), *layout))
    models = {}
    for uid, path, *transform in props:
        if path not in models:
            models[path] = _prop(read(path))
        if models[path] is None:
            continue
        faces = _placed(models[path], transform, layout)
        if faces is not None:
            add(uid, faces)
    states = door._states(read(door.MODEL), door._placement(read(door.AREA)))
    return tuple(
        _Corridor(np.concatenate([*meshes, state]),
                  np.concatenate([*sources, np.full(len(state), door.PROP_ID)]), _LOWER, _UPPER)
        for state in states
    )


def corridor(index_path):
    """Return (shut, lowered) for the fixed segment and default Body only."""
    try:
        index = unpack.Index(index_path)
        if index.build != 16042:
            raise ValueError(f"expected build 16042, got {index.build}")
        entries = {entry.path.lower(): entry for entry in index.entries}
        if len(entries) != len(index.entries):
            raise ValueError("duplicate mine archive entries")
        with closing(unpack.ArchiveData(unpack.archive_path_for(index_path))) as archive:
            def read(path):
                return b"".join(unpack.file_data(archive, entries[path]))

            return _scenes(entries, read)
    except (unpack.ArchiveError, lzma.LZMAError, struct.error, IndexError, KeyError, OverflowError) as exc:
        raise ValueError(f"invalid First Strike Mine data in {index_path}: {exc}") from exc
