"""Static upper-lab geometry for Exo-Lab Prime (world 2173, build 16042).

Derived from the client's area placement, SDEF sectors and M3 collision arrays.
The flags and state selection are estimates. Exclude likely sector boundaries
(low flag byte 8), keep only the first mesh state of props such as iris doors,
and add no faces for effects with an empty collision array. This cannot tell
whether a live door is open. No archive data is written to disk.
"""

from __future__ import annotations

import lzma
import struct
import sys
from contextlib import closing
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "archive"))
import unpack  # noqa: E402

AREA = "map/druseramicroinstance1/druseramicroinstance1.3f3f.area"
LAB = "art/structure/model/dungeon_kits/eldan_kit/exolabs/str_exolab_010"
DRESSING = LAB + "_str_exolab_010.6.dgn"
SECTORS = ("back1", "mainroom", "middle", "side1", "side2")


def _placement(area):
    # This dressing needs no world transform. Reject a changed placement rather
    # than accidentally testing paths against structure-local coordinates.
    start = area.index(b"pORP") + 8
    count, = struct.unpack_from("<I", area, start)
    for i in range(count):
        rec = start + 4 + 0x68 * i
        if struct.unpack_from("<II", area, rec + 0x5C) == (2993623, 6):
            if struct.unpack_from("<8f", area, rec + 0x1C) == (1, 0, 0, 0, 1, 0, 0, 0):
                return
    raise ValueError("missing or moved upper-lab placement")


def _triangles(data, nv, vo, ni, io):
    if not nv or not ni or ni % 3:
        raise ValueError("invalid triangle counts")
    vertices = np.frombuffer(data, "<f4", nv * 3, vo).reshape(-1, 3)
    indices = np.frombuffer(data, "<u4", ni, io).reshape(-1, 3)
    if indices.max() >= nv or not np.isfinite(vertices).all():
        raise ValueError("invalid triangle indices or vertices")
    return vertices[indices].astype(np.float64)


def _sector(data):
    if data[:8] != b"FEDS\x1e\0\0\0":
        raise ValueError("expected SDEF version 30")
    nv, vo, _, _, ni, io, nt, to = struct.unpack_from("<8Q", data, 0x38)
    if ni != 3 * nt:
        raise ValueError("inconsistent sector face count")
    arrays = memoryview(data)[0x1B0:]
    faces = _triangles(arrays, nv, vo, ni, io)
    flags = np.frombuffer(arrays, "<u2", nt, to)
    kept = faces[(flags & 0xFF) != 8]
    if not len(kept):
        raise ValueError("empty interior sector")
    return kept


def _prop(data):
    if data[:8] != b"LDOMd\0\0\0":
        raise ValueError("expected MODL version 100")
    count, offset = struct.unpack_from("<QQ", data, 0x490)
    start = 0x630 + offset
    if not count or start + count * 0x40 > len(data):
        raise ValueError("missing collision state table")
    # Offset fields are relative to the end of *all* state descriptors.
    nv, vo, ni, io = struct.unpack_from("<4Q", data, start + 0x10)
    if count == 1 and nv == ni == 0:
        return None
    return _triangles(memoryview(data)[start + count * 0x40:], nv, vo, ni, io)


def _placements(data, dressing=6):
    # As in tools/research/npe/prop_bindings.py, the string table follows
    # count fixed-size records. Each model name is a UTF-16LE string.
    count, = struct.unpack_from("<I", data, 8)
    base = 0x30 + 0x80 * count
    if data[:4] != struct.pack("<I", dressing) or not count or base > len(data):
        raise ValueError("invalid structure dressing")
    seen = set()
    for i in range(count):
        rec = 0x30 + 0x80 * i
        uid, = struct.unpack_from("<I", data, rec)
        if not uid or uid in seen:
            raise ValueError(f"invalid prop ID {uid}")
        seen.add(uid)
        pointer, = struct.unpack_from("<Q", data, rec + 0x10)
        start = base + pointer
        end = start
        while end + 1 < len(data) and data[end:end + 2] != b"\0\0":
            end += 2
        if end == start or end + 1 >= len(data):
            raise ValueError(f"missing model path for prop {uid}")
        path = data[start:end].decode("utf-16le").replace("\\", "/").lower()
        scale, = struct.unpack_from("<f", data, rec + 0x30)
        pos = struct.unpack_from("<3f", data, rec + 0x40)
        quat = struct.unpack_from("<4f", data, rec + 0x50)
        yield uid, path, scale, pos, quat


def _place(faces, scale, pos, quat):
    if (not np.isfinite((scale, *pos, *quat)).all() or scale <= 0
            or abs(np.dot(quat, quat) - 1) > 0.001):
        raise ValueError("invalid prop transform")
    x, y, z, w = quat
    rotation = np.array([
        [1 - 2*(y*y + z*z), 2*(x*y - z*w), 2*(x*z + y*w)],
        [2*(x*y + z*w), 1 - 2*(x*x + z*z), 2*(y*z - x*w)],
        [2*(x*z - y*w), 2*(y*z + x*w), 1 - 2*(x*x + y*y)],
    ])
    return (faces @ rotation.T) * scale + pos


def _load(read):
    meshes = []
    sources = []

    def add(uid, faces):
        meshes.append(faces)
        sources.append(np.full(len(faces), uid, dtype=np.int64))

    _placement(read(AREA))
    for number, sector in enumerate(SECTORS, 1):
        add(-number, _sector(read(f"{LAB}.sector_interior_{sector}.i3")))
    models = {}
    for uid, path, scale, pos, quat in _placements(read(DRESSING)):
        if path not in models:
            models[path] = _prop(read(path))
        if models[path] is not None:
            add(uid, _place(models[path], scale, pos, quat))
    if len(meshes) == len(SECTORS):
        raise ValueError("no lab prop collision geometry")
    return np.concatenate(meshes), np.concatenate(sources)


def load(index_path: str) -> tuple[np.ndarray, np.ndarray]:
    """Return world XYZ triangles (float64 N×3×3) and int64 source IDs.

    IDs -1 through -5 index SECTORS in order. Positive IDs are dressing-local
    prop IDs. Missing or malformed input raises ValueError or OSError.
    """
    try:
        index = unpack.Index(index_path)
        if index.build != 16042:
            raise ValueError(f"expected build 16042, got {index.build}")
        entries = {e.path.lower(): e for e in index.entries}
        with closing(unpack.ArchiveData(unpack.archive_path_for(index_path))) as archive:
            def read(path):
                if path not in entries:
                    raise ValueError(f"missing geometry file {path}")
                return b"".join(unpack.file_data(archive, entries[path]))

            return _load(read)
    except (unpack.ArchiveError, lzma.LZMAError, struct.error, IndexError, OverflowError) as exc:
        raise ValueError(f"invalid lab data in {index_path}: {exc}") from exc
