"""Synthetic and installed-client world-to-area lookup checks."""

from contextlib import closing
import os
from pathlib import Path
import struct
import unittest

from world_tiles import WorldTiles


def table(*rows):
    # Two fields, 16-byte records followed by strings relative to offset 192.
    data = bytearray(192 + 16 * len(rows))
    data[96:108] = "World\0".encode("utf-16le")
    struct.pack_into("<QQHHI", data, 112, 3, 0, 3, 0, 0)
    struct.pack_into("<QQHHI", data, 136, 10, 6, 130, 0, 0)
    data[160:186] = "ID\0assetPath\0".encode("utf-16le")
    for i, (wid, path) in enumerate(rows):
        struct.pack_into("<I4xQ", data, 192 + i * 16, wid, len(data) - 192 if path else 0)
        data.extend((path + "\0").encode("utf-16le"))
    struct.pack_into("<4sI11Q", data, 0, b"LBTD", 0, 6, 0, 16, 2, 16, len(rows),
                     len(data) - 192, 96, 0, 0, 0)
    return bytes(data)


class WorldTilesTest(unittest.TestCase):
    def test_distinct_worlds_can_use_the_same_map_and_have_independent_results(self):
        a = "map/set_one/set_one.3f41.area"
        b = "map/set_one/set_one.401a.area"
        index = {"db/world.tbl": table((7, "Map\\Set_One"), (10, "map/SET_ONE")), a: b"", b: b""}
        tiles = WorldTiles(index, index.__getitem__)
        self.assertEqual(tiles.world_ids, {7, 10})
        self.assertEqual(tiles.tiles(7), {(65, 63): a, (26, 64): b})
        tiles.tiles(7).clear()
        self.assertEqual(tiles.tiles(10)[65, 63], a)

    def test_only_full_detail_files_of_the_requested_map_count(self):
        index = {"db/world.tbl": table((3, "Map\\First"), (4, "Map\\Second"), (5, "")),
                 "map/first/first_low.4040.area": b"", "map/first/other.4040.area": b"",
                 "map/first/first.4040.area.bak": b"", "map/second/second.4040.area": b""}
        tiles = WorldTiles(index, index.__getitem__)
        self.assertEqual(tiles.world_ids, {4})
        for wid in (3, 5, 6):
            self.assertEqual(tiles.tiles(wid), {})

    def test_structural_errors_and_duplicate_ids_are_rejected(self):
        data = table((1, "map/test"))
        duplicate = table((1, "map/test"), (1, "map/other"))
        bad_offset = data[:200] + struct.pack("<Q", 2) + data[208:]
        with self.assertRaises(ValueError):
            WorldTiles({}, lambda _: data)
        for sample in (data[:25], data[:-2], duplicate, bad_offset,
                       data.replace("ID".encode("utf-16le"), b"x\0y\0"),
                       data[:-2] + b"x\0"):
            index = {"db/world.tbl": sample}
            with self.assertRaises(ValueError):
                WorldTiles(index, index.__getitem__)

    @unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "needs build 16042")
    def test_installed_maps_match_known_placements_and_coordinate_order(self):
        from exolab import unpack
        path = Path(os.environ["WILDSTAR_CLIENT_INDEX"])
        index = unpack.Index(path)
        entries = {e.path.lower(): e for e in index.entries}
        with closing(unpack.ArchiveData(unpack.archive_path_for(path))) as archive:
            tiles = WorldTiles(entries, lambda p: b"".join(unpack.file_data(archive, entries[p])))
        self.assertEqual(len(tiles.world_ids), 1767)
        self.assertEqual(tiles.tiles(51)[71, 56], "map/eastern/eastern.3847.area")
        self.assertEqual(tiles.tiles(426)[72, 53], "map/eastern/eastern.3548.area")
        self.assertEqual(tiles.tiles(2173)[63, 63],
                         "map/druseramicroinstance1/druseramicroinstance1.3f3f.area")
        self.assertEqual(len({p for wid in tiles.world_ids for p in tiles.tiles(wid).values()}), 14542)
