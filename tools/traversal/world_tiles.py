"""Find the full-detail area files for a world from its World.tbl assetPath."""

from pathlib import Path
import re
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tbl_extractor"))
from tbl_extractor import DataType, GameTableField, GameTableHeader, TblExtractor

_TABLE = "db/world.tbl"
# Matching the directory name also excludes the low-detail <map>_Low copies.
_AREA = re.compile(r"(map/([^/]+))/\2\.([0-9a-f]{2})([0-9a-f]{2})\.area")


def _assets(data):
    """Read just ID and assetPath from the in-memory table. No extracted files."""
    start = GameTableHeader.STRUCT_SIZE
    if len(data) < start:
        raise ValueError("truncated World.tbl")
    header = GameTableHeader.from_bytes(data)
    fields = start + header.field_offset
    stride = GameTableField.STRUCT_SIZE
    names = (fields + header.field_count * stride + 15) & ~15
    records = start + header.record_offset
    strings = records + header.record_count * header.record_size
    end = records + header.total_record_size
    if (header.signature != TblExtractor.SIGNATURE or header.field_count < 2
            or header.record_size < 16 or not header.record_count
            or not names <= records <= strings <= end <= len(data)):
        raise ValueError("invalid World.tbl header")
    # Check the layout before reading the aligned string offset at byte 8.
    for i, (name, kind) in enumerate((("ID", DataType.UINT), ("assetPath", DataType.STRING))):
        pos = fields + i * stride
        field = GameTableField.from_bytes(data[pos:pos + stride])
        lo = names + field.name_offset
        hi = lo + field.name_length * 2
        if (hi > records or field.data_type != kind
                or data[lo:hi].decode("utf-16le").rstrip("\0") != name):
            raise ValueError("unexpected World.tbl columns")

    assets = {}
    for pos in range(records, strings, header.record_size):
        world_id, offset = struct.unpack_from("<I4xQ", data, pos)
        if world_id in assets:
            raise ValueError(f"duplicate World.tbl ID {world_id}")
        if not offset:
            assets[world_id] = ""
            continue
        lo = hi = records + offset
        if offset % 2 or lo < strings or lo >= end:
            raise ValueError("invalid World.tbl asset path offset")
        while hi + 1 < end and data[hi:hi + 2] != b"\0\0":
            hi += 2
        if hi + 1 >= end:
            raise ValueError("unterminated World.tbl asset path")
        assets[world_id] = data[lo:hi].decode("utf-16le").replace("\\", "/").lower()
    return assets


class WorldTiles:
    """Index the client's map assets, not playable boundaries or world phases.

    Several worlds can share one map. World.tbl chunk bounds are approximate
    and even some WorldLocation2 points lie outside them. A missing full-detail
    tile is unknown. Never substitute another world or a low-detail copy.
    """

    def __init__(self, entries, read):
        if _TABLE not in entries:
            raise ValueError("missing World.tbl")
        maps = {}
        for path in entries:
            if not path.endswith(".area"):
                continue
            match = _AREA.fullmatch(path)
            if match:
                folder, _, zz, xx = match.groups()
                # Same convention as tools/terrain/extract_terrain.py. The
                # client names tiles ZZXX. The lookup uses (X, Z) instead.
                key = int(xx, 16), int(zz, 16)
                tiles = maps.setdefault(folder, {})
                if key in tiles:
                    raise ValueError(f"duplicate area tile {path}")
                tiles[key] = path

        assets = _assets(read(_TABLE))
        self._worlds = {wid: maps[path] for wid, path in assets.items() if path in maps}
        self.world_ids = frozenset(self._worlds)

    def tiles(self, world_id):
        """Return {(tile_x, tile_z): archive path}, or {} for an unmapped world."""
        return self._worlds.get(world_id, {}).copy()
