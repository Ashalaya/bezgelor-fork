"""Build 16042 terrain triangles in world coordinates, Y up.

Map files use ZZXX hex tile names. Each tile spans 512 m and stores up to
16 by 16 cells in row-major order, Z outer. See tools/terrain/extract_terrain.py
for the height fields and BezgelorData.Terrain.interpolate for the diagonal.
"""

import struct

import numpy as np


def _heightmaps(data):
    """Yield sparse cell numbers and offsets to their 19 by 19 height grids."""
    if data[:8] not in (b"aera\0\0\0\0", b"AERA\0\0\0\0"):
        raise ValueError("unsupported terrain area")
    offset = 8
    found = False
    while offset < len(data):
        if offset + 8 > len(data):
            raise ValueError("truncated area chunk header")
        tag, size = struct.unpack_from("<4sI", data, offset)
        pos = offset + 8
        offset = pos + size
        if offset > len(data):
            raise ValueError("truncated area chunk")
        if tag != b"KNHC":
            continue
        if found:
            raise ValueError("duplicate terrain chunk")
        found = True
        index = 0
        while pos < offset:
            if pos + 8 > offset:
                raise ValueError("truncated terrain cell header")
            info, flags = struct.unpack_from("<II", data, pos)
            index += info >> 24  # number of missing cells before this one
            size = info & 0xFFFFFF  # includes flags, excludes info
            pos += 4
            if index >= 256 or size < 4 or pos + size > offset:
                raise ValueError("invalid terrain cell")
            if flags & 1:
                if size < 4 + 19 * 19 * 2:
                    raise ValueError("truncated terrain heightmap")
                yield index, pos + 4
            pos += size
            index += 1


# Join (+X, 0) to (0, +Z) across each 2 m square. Both triangles face up.
_Z, _X = np.indices((17, 17))
_BASE = (17 * _Z + _X)[:-1, :-1].reshape(-1, 1, 1)
_TRIANGLES = (_BASE + [[0, 17, 1], [18, 1, 17]]).reshape(-1, 3)


def faces(data, tile_x, tile_z, lower, upper):
    """Return terrain triangles whose world bounding boxes meet the XYZ window.

    No extrapolation across missing cells or empty vertices. The high bit is
    a flag of uncertain meaning. Conservatively omit every triangle touching
    one of these vertices so a possible terrain opening cannot support a walk.
    """
    if any(type(i) is not int or not 0 <= i < 128 for i in (tile_x, tile_z)):
        raise ValueError("invalid terrain tile")
    lower, upper = np.asarray(lower, dtype=float), np.asarray(upper, dtype=float)
    if (lower.shape != (3,) or upper.shape != (3,) or not np.isfinite((lower, upper)).all()
            or (upper < lower).any()):
        raise ValueError("invalid terrain bounds")

    result = []
    for index, offset in _heightmaps(data):
        x = (tile_x - 64) * 512 + (index % 16) * 32
        z = (tile_z - 64) * 512 + (index // 16) * 32
        if x > upper[0] or x + 32 < lower[0] or z > upper[2] or z + 32 < lower[2]:
            continue
        # Drop the border used by the adjacent cells.
        raw = np.frombuffer(data, "<u2", 361, offset).reshape(19, 19)[1:-1, 1:-1].ravel()
        # tools/spawn_heights/floor_pass.py treats heights <= -2047 m as empty.
        valid = (raw > 8) & (raw < 0x8000)
        vertices = np.column_stack((x + 2 * _X.ravel(), raw / 8.0 - 2048, z + 2 * _Z.ravel()))
        triangles = vertices[_TRIANGLES[valid[_TRIANGLES].all(axis=1)]]
        keep = ((triangles.max(axis=1) >= lower) & (triangles.min(axis=1) <= upper)).all(axis=1)
        if keep.any():
            result.append(triangles[keep])
    return np.concatenate(result) if result else np.empty((0, 3, 3))
