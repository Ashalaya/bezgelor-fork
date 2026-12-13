"""Whole-map checks, using synthetic archives and optional installed examples."""

import os
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import numpy as np

from mine import MINE_SIDE, CHAMBER_SIDE
from test_ground import area, cell
from test_placements import area as objects, IDENTITY
from walk import Body
from world_geometry import WorldGeometry, _near_path, _nearby_mesh, _tiles


def synthetic(test):
    entries = [SimpleNamespace(path=name) for name in ("flat.area", "gate.m3", "db/world.tbl")]
    patches = [
        patch("world_geometry.unpack.Index", return_value=SimpleNamespace(build=16042, entries=entries)),
        patch("world_geometry.unpack.ArchiveData"),
        patch("world_geometry.WorldTiles"),
    ]
    for item in patches:
        item.start()
        test.addCleanup(item.stop)
    world = WorldGeometry(Path("archive.index"))
    test.addCleanup(world.close)
    world.maps.tiles.return_value = {(64, 64): "flat.area"}
    obj = objects((99, 0, 0, "gate.m3", (0, 0, 0), IDENTITY))
    world._read = Mock(return_value=area(cell()) + obj[8:])
    return world


class WorldGeometryTest(unittest.TestCase):
    def test_diagonal_tiles_and_radius_at_seams(self):
        points = np.array([[100, 0, 100], [600, 0, 900]])
        self.assertEqual(_tiles(points, .5), [(64, 64), (64, 65), (65, 65)])
        self.assertEqual(_tiles(np.array([[-.25, 0, 2], [-.3, 0, 6]]), .5), [(63, 64), (64, 64)])
        with self.assertRaisesRegex(ValueError, "shorter"):
            _tiles(np.array([[0, 0, 0], [25000, 0, 0]]), .5)

    def test_static_terrain_and_dynamic_prop_selection_are_independent(self):
        geometry = synthetic(self)
        wall = np.array([[[3., 0., 1.], [3., 3., 1.], [3., 0., 5.]]])
        crossing = [(4, 0, 4), (8, 0, 4)]
        watched = set()
        with patch("world_geometry.collision_states", return_value=(wall, wall - [0, 10, 0])):
            missing = geometry.check(52, crossing)
            self.assertEqual((missing.status, missing.leg, missing.position), ("unknown", None, None))
            self.assertEqual(geometry.check(52, crossing, states={1099: 9}).status, "unknown")
            shut = geometry.check(52, crossing, states={1099: 3})
            self.assertEqual((shut.status, shut.source), ("blocked", 1099))
            self.assertEqual(geometry.check(52, crossing, states={1099: 4}, watched=watched).status,
                             "clear")
            self.assertEqual(watched, {1099})
            self.assertEqual(geometry.check(52, [(4, 0, 12), (8, 0, 12)]).status, "clear")
        self.assertEqual(geometry._read.call_count, 2)

    def test_missing_assets_and_missing_footprint_tiles_are_unknown(self):
        geometry = synthetic(self)
        for a, b in (((1, 0, 1), (2, 0, 1)), ((.2, 0, 1), (2, 0, 1))):
            self.assertEqual(geometry.check(52, [a, b]).status, "unknown")
        geometry.maps.tiles.return_value = {}
        self.assertIn("no full-detail map", geometry.check(100, [(0, 0, 1), (2, 0, 1)]).reason)

    def test_ambiguous_rotations_and_distant_states(self):
        tri = np.array([[[0., 0., 0.], [0., 0., 1.], [1., 0., 1.]]])
        route = np.array([[0., 0., 4.], [4., 0., 0.]])
        self.assertFalse(_near_path(tri, route, Body()))
        self.assertTrue(_near_path(tri + [2, 0, 2], route, Body()))
        wrong = ((1, (0, 0, 0), (0, 1.5, 0, 0)),)
        with self.assertRaisesRegex(ValueError, "uncertain"):
            _nearby_mesh(tri, wrong, (-2, -2, -2), (2, 2, 2))
        self.assertFalse(len(_nearby_mesh(tri, wrong, (20, 20, 20), (22, 22, 22))))


@unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "needs build 16042")
class InstalledWorldTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.geometry = WorldGeometry(os.environ["WILDSTAR_CLIENT_INDEX"])
        cls.addClassCleanup(cls.geometry.close)

    def test_unrelated_maps_including_tile_boundary_and_static_obstacles(self):
        for world, a, b, status, uid in (
            (3335, (510, -853.125, 2), (514, -852.75, 2), "clear", None),
            (1149, (70, -987, 914), (78, -988, 914), "clear", None),
            (1061, (3562, -1023.375, 1224), (3570, -1023.875, 1224), "clear", None),
            (3335, (404, -846.875, 126), (412, -845.875, 126), "blocked", 7113101),
            (22, (-184, -1015.25, -1326), (-176, -1014.625, -1326), "blocked", 4470956),
        ):
            with self.subTest(world=world, start=a):
                result = self.geometry.check(world, [a, b])
                self.assertEqual((result.status, result.source), (status, uid), result)

    def test_mine_does_not_require_the_old_line(self):
        route = [(x, y, z + .15) for x, y, z in (CHAMBER_SIDE, MINE_SIDE)]
        self.assertEqual(self.geometry.check(51, route).status, "unknown")
        for state, expected in ((3, "blocked"), (4, "clear")):
            result = self.geometry.check(51, route, states={884629: state})
            self.assertEqual(result.status, expected, result)
