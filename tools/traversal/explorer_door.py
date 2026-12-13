"""Read both collision meshes of First Strike Mine's Explorer Door in world 51.

The indices give the M3 table order. The second mesh is below the first.
The meshes alone give no information about a live door's selected state.
"""

import lzma
import struct
from contextlib import closing

import numpy as np

from exolab import _place, _triangles, unpack

PROP_ID = 884629
AREA = "map/eastern/eastern.3847.area"
MODEL = "art/prop/natural/rock/prp_rockdoor_sandstoneplatedmedium_grey_000.m3"

# This comparison depends on a specific placement and mesh ordering. Pin the
# two build 16042 archive entries. unpack.file_data verifies the stored bytes.
_ENTRIES = {
    AREA: "5d4428067edb5717c2ce6f2dd2f6520fd60f64ed",
    MODEL: "02eb02ff52edfd4b5c489b3892063e5f3bdf6498",
}


def _prop_tables(area):
    if area[:8] != b"aera\0\0\0\0":
        raise ValueError("unsupported Explorer Door area")
    # Walk top-level chunks so a byte pattern inside terrain cannot act as a prop table.
    offset = 8
    while offset < len(area):
        if offset + 8 > len(area):
            raise ValueError("truncated area chunk header")
        tag, size = struct.unpack_from("<4sI", area, offset)
        start = offset + 8
        offset = start + size
        if offset > len(area):
            raise ValueError("truncated area chunk")
        if tag == b"pORP":
            yield area[start:offset]


def _placement(area):
    transform = None
    for chunk in _prop_tables(area):
        # See tools/research/npe/prop_bindings.py. Area model offsets start
        # at the chunk payload, unlike dressing-local offsets in exolab.py.
        size = len(chunk)
        if size < 4:
            raise ValueError("missing area prop count")
        count, = struct.unpack_from("<I", chunk)
        end = 4 + count * 0x68
        if end > size:
            raise ValueError("truncated area prop table")
        for rec in range(4, end, 0x68):
            uid, = struct.unpack_from("<I", chunk, rec + 0x5C)
            if uid != PROP_ID:
                continue
            if transform is not None:
                raise ValueError("duplicate Explorer Door placement")
            pointer, = struct.unpack_from("<I", chunk, rec + 0x14)
            expected = (MODEL.replace("/", "\\") + "\0").encode("utf-16le")
            if pointer < end or pointer % 2 or chunk[pointer:pointer + len(expected)].lower() != expected:
                raise ValueError("unexpected Explorer Door model")
            scale, *values = struct.unpack_from("<8f", chunk, rec + 0x1C)
            transform = scale, values[4:], values[:4]
    if transform is None:
        raise ValueError("missing Explorer Door placement")
    return transform


def _states(model, transform):
    if len(model) < 0x630 or model[:8] != b"LDOMd\0\0\0":
        raise ValueError("expected Explorer Door MODL version 100")
    count, offset = struct.unpack_from("<QQ", model, 0x490)
    start = 0x630 + offset
    end = start + count * 0x40
    if count != 2 or end > len(model):
        raise ValueError("expected two Explorer Door collision states")
    # Both records address a single array block after the descriptor table.
    arrays = memoryview(model)[end:]
    states = []
    for rec in range(start, end, 0x40):
        nv, vo, ni, io = struct.unpack_from("<4Q", model, rec + 0x10)
        if vo + 12 * nv > len(arrays) or io + 4 * ni > len(arrays):
            raise ValueError("truncated Explorer Door collision arrays")
        states.append(_place(_triangles(arrays, nv, vo, ni, io), *transform))
    return tuple(states)


def load_states(index_path):
    """Return two world-space triangle arrays, each of shape (324, 3, 3)."""
    try:
        index = unpack.Index(index_path)
        if index.build != 16042:
            raise ValueError(f"expected build 16042, got {index.build}")
        entries = {}
        for entry in index.entries:
            path = entry.path.lower()
            if path in _ENTRIES:
                if path in entries or entry.sha1.hex() != _ENTRIES[path]:
                    raise ValueError(f"duplicate or changed geometry file {path}")
                entries[path] = entry
        if entries.keys() != _ENTRIES.keys():
            raise ValueError("missing Explorer Door area or model")
        with closing(unpack.ArchiveData(unpack.archive_path_for(index_path))) as archive:
            def read(path):
                return b"".join(unpack.file_data(archive, entries[path]))

            transform = _placement(read(AREA))
            return _states(read(MODEL), transform)
    except (unpack.ArchiveError, lzma.LZMAError, struct.error, IndexError, OverflowError) as exc:
        raise ValueError(f"invalid Explorer Door data in {index_path}: {exc}") from exc
