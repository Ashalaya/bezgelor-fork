"""Tests of tools/placement_check. Run: python -I -m unittest discover -s tools/placement_check -v

The geometry and verdict tests use small hand-made scenes and need only NumPy. The control-point test reads
the client archive and runs only when WILDSTAR_CLIENT_INDEX names a build 16042 ClientData.index.
"""

import json
import os
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import numpy as np  # noqa: E402

import placement_check as pc  # noqa: E402
import units  # noqa: E402
from geometry import Patch, Scene, look, spots  # noqa: E402


def square(y, size=10.0, src=0, flip=False):
    """Two triangles of a level square at height y around the origin, facing up (or down)."""
    a, b, c, d = (-size, y, -size), (size, y, -size), (size, y, size), (-size, y, size)
    tris = [(a, d, c), (a, c, b)] if not flip else [(a, c, d), (a, b, c)]
    return [list(t) for t in tris], [src, src]


def box(lo, hi, src):
    """A closed box prop: twelve triangles, normals out."""
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    p = [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (x0, y1, z0), (x1, y1, z0), (x1, y1, z1), (x0, y1, z1)]
    quads = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    tris = []
    for a, b, c, d in quads:
        tris += [(p[a], p[b], p[c]), (p[a], p[c], p[d])]
    return [list(t) for t in tris], [src] * 12


def patch(*parts, names=None):
    faces = np.array([t for f, _ in parts for t in f], float)
    ids = np.array([i for _, s in parts for i in s], np.int64)
    return Patch(faces, ids, names or {7: 'Art/Prop/crate.m3'})


def judge(p, pos, **unit):
    u = dict(unit, pos=pos)
    seen = look(p, pos)
    found = spots(p, pos) if pc.suspect(u, seen) else []
    return pc.verdict(u, seen, found[0] if found else None)


class Verdicts(unittest.TestCase):
    def test_a_unit_on_the_ground_is_fine(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 0.0, 0.0))[0], 'fine')

    def test_a_unit_three_metres_up_floats(self):
        v, why = judge(patch(square(0.0)), (0.0, 3.0, 0.0))
        self.assertEqual(v, 'floating')
        self.assertIn('3.00 m above the floor', why)

    def test_a_unit_just_over_the_ground_is_fine(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 0.9, 0.0))[0], 'fine')

    def test_a_unit_half_a_metre_under_the_ground_is_sunk(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, -0.5, 0.0))[0], 'sunk')

    def test_a_unit_buried_a_metre_under_the_ground_is_sunk_not_fine(self):
        p = patch(square(0.0))
        for y in (-0.65, -1.0, -1.4):
            v, why = judge(p, (0.0, y, 0.0))
            self.assertEqual(v, 'sunk', (y, why))

    def test_a_unit_deep_under_the_terrain_is_sunk_with_or_without_a_far_floor_below(self):
        v, why = judge(patch(square(0.0)), (0.0, -3.0, 0.0))
        self.assertEqual(v, 'sunk', why)
        far = patch(square(0.0), square(-20.0, src=-5))
        v, why = judge(far, (0.0, -3.0, 0.0))
        self.assertEqual(v, 'sunk', why)
        self.assertIn('3.00 m below the terrain', why)

    def test_a_unit_in_a_cave_under_the_terrain_is_judged_by_the_cave(self):
        cave = patch(square(0.0), square(-8.0, src=-5))
        self.assertEqual(judge(cave, (0.0, -8.0, 0.0))[0], 'fine')
        self.assertEqual(judge(cave, (0.0, -5.5, 0.0))[0], 'floating', 'nearer to the cave floor than to the ground')

    def test_terrain_far_over_a_hall_does_not_bury_a_unit_in_it(self):
        ground = patch(square(0.0))
        self.assertEqual(judge(ground, (0.0, -9.9, 0.0))[0], 'sunk')
        self.assertEqual(judge(ground, (0.0, -37.0, 0.0))[0], 'no surface')

    def test_a_building_floor_over_a_unit_is_not_the_terrain(self):
        house = patch(square(0.0, src=-5))
        self.assertEqual(judge(house, (0.0, -3.0, 0.0))[0], 'no surface')

    def test_a_unit_up_to_two_metres_over_the_terrain_is_lowered_onto_it(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 1.9, 0.0))[0], 'fine')
        self.assertEqual(judge(patch(square(0.0)), (0.0, 2.1, 0.0))[0], 'floating')
        self.assertEqual(judge(patch(square(0.0)), (0.0, 1.9, 0.0), keep_height=True)[0], 'floating')
        self.assertEqual(judge(patch(square(0.0, src=-5)), (0.0, 1.9, 0.0))[0], 'floating', 'a building floor')

    def test_a_unit_that_does_not_walk_is_not_lowered(self):
        for how in ('tipped', 'off_ground'):
            self.assertEqual(judge(patch(square(0.0)), (0.0, 1.9, 0.0), **{how: True})[0], 'floating', how)

    def test_a_lowered_unit_in_a_scene_with_an_unreadable_piece_is_unknown(self):
        faces, ids = square(0.0)
        scene = Scene(np.array(faces, float), np.array(ids, np.int64), [-10] * 3, [10] * 3)

        class Geo:
            bad = []

            def scene(self, *_):
                return scene, {}, self.bad

        unit = {'creature': 1, 'pos': [0.0, 1.5, 0.0]}
        geo = Geo()
        self.assertEqual(pc.check_world(geo, 1, [unit], {})[0]['verdict'], 'fine')
        geo.bad = [('Art/house.m3', 'unreadable')]
        got = pc.check_world(geo, 1, [unit], {})[0]
        self.assertEqual((got['verdict'], got['judged']), ('unknown', False), 'the floor may be the missing piece')
        self.assertIn('house.m3', got['why'])

    def test_hovering_and_swimming_creatures_are_known_from_their_flags(self):
        with tempfile.TemporaryDirectory() as data, mock.patch.dict(os.environ, {'BEZGELOR_DATA_DIR': data}):
            self.assertIsNone(pc.creatures())
            rows = [{'ID': 1, 'flags': 0, 'description': 'a'}, {'ID': 2, 'flags': 0x1000},
                    {'ID': 3, 'flags': 0x1000, 'creature2ArcheTypeId': 29}, {'ID': 4, 'flags': 0x200}]
            with open(os.path.join(data, 'creatures_part1.json'), 'w') as f:
                json.dump({'creature2': rows}, f)
            names, off_ground = pc.creatures()
        self.assertEqual((names[1], off_ground), ('a', {2, 4}))

    def test_a_unit_with_no_readable_ground_under_a_surface_a_metre_over_it_is_sunk_though_a_spot_lies_by(self):
        # the surface a metre up is also the nearest standing spot, so the "ground not readable" exception must not
        # excuse a unit that is buried under it
        v, why = judge(patch(square(1.0)), (0.0, 0.0, 0.0))
        self.assertEqual(v, 'sunk', why)

    def test_a_unit_inside_a_crate_is_inside_a_prop_and_gets_a_spot_beside_it(self):
        p = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7))
        v, why = judge(p, (0.0, 0.0, 0.0))
        self.assertEqual(v, 'inside a prop')
        self.assertIn('crate.m3', why)
        spot = spots(p, (0.0, 0.0, 0.0))[0]
        self.assertGreater(spot[0], 1.0, 'the nearest free spot is off the crate, more than a metre away')

    def test_a_unit_inside_an_invisible_collision_volume_is_told_apart_from_a_prop(self):
        names = {7: 'Art/Prop/Collision/collision_cube_equal_000.m3', 8: 'Art/Prop/crate.m3'}
        alone = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7), names=names)
        self.assertEqual(judge(alone, (0.0, 0.0, 0.0))[0], 'inside a collision volume')
        both = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7), box((-0.5, 0, -0.5), (0.5, 1, 0.5), 8), names=names)
        v, why = judge(both, (0.0, 0.0, 0.0))
        self.assertEqual(v, 'inside a prop', 'a visible prop around the unit still counts as a prop')
        self.assertIn('crate.m3', why)

    def test_a_unit_far_below_a_platform_with_an_inner_face_is_not_inside_it(self):
        # a closed platform 30 m up plus one inner face: three crossings above the unit, none below
        p = patch(square(0.0), box((-2, 30, -2), (2, 31, 2), 7), (square(30.5, 2.0, 7)[0], [7, 7]))
        self.assertEqual(judge(p, (0.0, 0.0, 0.0))[0], 'fine')

    def test_a_unit_on_a_crate_floats_over_nothing_but_stands_on_its_top(self):
        p = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7))
        self.assertEqual(judge(p, (0.0, 1.5, 0.0))[0], 'fine')

    def test_a_unit_over_a_hole_has_no_surface(self):
        self.assertEqual(judge(patch(square(-50.0, size=2.0)), (8.0, 0.0, 8.0))[0], 'no surface')

    def test_a_downward_face_is_no_floor(self):
        self.assertEqual(judge(patch(square(0.0, flip=True)), (0.0, 0.0, 0.0))[0], 'no surface')


class Units(unittest.TestCase):
    def write(self, root, path, doc):
        full = os.path.join(root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        json.dump(doc, open(full, 'w'))

    def test_every_source_is_read_and_captured_data_is_not(self):
        with tempfile.TemporaryDirectory() as root:
            d = units.DATA
            self.write(root, d + 'designed_spawns.json', {'spawns': [
                {'world_id': 22, 'creature_id': 1, 'position': [1, 2, 3]}]})
            self.write(root, d + 'designed_scenery.json', {'spawns': [
                {'world_id': 22, 'creature_id': 2, 'position': [1, 2, 3]}]})
            self.write(root, d + 'designed_live_event_spawns.json', {'events': {'winterfest': {'spawns': [
                {'world_id': 51, 'creature_id': 3, 'position': [4, 5, 6]}]}}})
            self.write(root, d + 'designed_spawn_moves.json', {'moves': [
                {'world_id': 51, 'creature_id': 4, 'from': [0, 0, 0], 'to': [7, 8, 9]}]})
            self.write(root, d + 'creature_spawns.json', {'zone_spawns': [
                {'world_id': 22, 'creature_spawns': [{'creature_id': 9, 'position': [0, 0, 0]}]}]})
            self.write(root, d + 'instances/a.json', {'world_id': 3094, 'spawns': [
                {'id': 'x', 'creature_id': {'normal': 5}, 'position': [1, 1, 1]},
                {'id': 'no creature', 'position': [2, 2, 2]}],
                'instances': [{'world_id': 3095, 'doors': [{'creature_id': 6, 'position': [3, 3, 3]}]}]})
            got = units.collect(units.working_tree(root))
        self.assertEqual(sorted((u['source'], u['world'], u['creature']) for u in got), [
            ('designed_scenery', 22, 2), ('designed_spawns', 22, 1), ('instances/a.json', 3094, 5),
            ('instances/a.json', 3095, 6), ('live_event:winterfest', 51, 3), ('spawn_moves', 51, 4)])
        moved = next(u for u in got if u['source'] == 'spawn_moves')
        self.assertEqual(moved['pos'], [7.0, 8.0, 9.0], 'a moved unit is checked where it is moved to')

    def test_the_height_and_prop_marks_of_an_entry_are_read(self):
        with tempfile.TemporaryDirectory() as root:
            at = {'world_id': 22, 'creature_id': 1, 'position': [1, 2, 3]}
            self.write(root, units.DATA + 'designed_spawns.json', {'spawns': [
                at, dict(at, keep_height=True), dict(at, role='display'), dict(at, active_prop_id=77),
                dict(at, roll=-90.0)]})
            self.write(root, units.DATA + 'instances/a.json', {'world_id': 3, 'spawns': [
                dict(at, world_id=3, keep_height=True, active_prop_id=78)]})
            got = units.collect(units.working_tree(root))
        self.assertEqual([(u['keep_height'], u['on_prop']) for u in got],
                         [(False, False), (True, False), (True, False), (False, True), (False, False), (True, True)])
        self.assertEqual([u['tipped'] for u in got], [False] * 4 + [True, False])
        self.assertTrue(pc.not_judged(got[3]))
        self.assertFalse(pc.not_judged(got[0]))

    def test_a_unit_counts_as_changed_only_when_it_moves(self):
        a = {'world': 51, 'creature': 1, 'pos': [1.0, 2.0, 3.0]}
        self.assertEqual(units.key(a), units.key(dict(a, pos=[1.001, 2.0, 3.0])))
        self.assertNotEqual(units.key(a), units.key(dict(a, pos=[1.0, 2.5, 3.0])))


class Baseline(unittest.TestCase):
    def result(self, world, verdict, pos=(1.0, 2.0, 3.0)):
        return {'source': 'designed_spawns', 'world': world, 'creature': 5, 'pos': list(pos), 'verdict': verdict,
                'judged': True}

    def test_a_finding_in_the_baseline_is_known_and_a_new_one_is_not(self):
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, 'baseline.json')
            pc.write_baseline(path, [self.result(51, 'floating'), self.result(51, 'fine', (9, 9, 9))], {51})
            known = pc.load_baseline(path)
            self.assertIn(pc.baseline_key(self.result(51, 'floating', (1.001, 2.0, 3.0))), known)
            self.assertNotIn(pc.baseline_key(self.result(51, 'sunk')), known, 'another verdict is a new finding')
            self.assertNotIn(pc.baseline_key(self.result(51, 'floating', (1.0, 2.5, 3.0))), known, 'a moved unit')
            self.assertEqual(len(known), 1, 'a fine unit is not recorded')

    def test_a_unit_nobody_could_read_is_a_finding_but_a_fine_or_unjudged_one_is_not(self):
        unread = dict(self.result(51, 'unknown'), judged=False)
        self.assertTrue(pc.is_finding(unread), 'a new unreadable unit fails the check')
        self.assertFalse(pc.is_finding(self.result(51, 'fine')))
        self.assertFalse(pc.is_finding(dict(self.result(51, 'floating'), judged=False)), 'a light or a flyer')
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, 'baseline.json')
            pc.write_baseline(path, [unread], {51})
            self.assertIn(pc.baseline_key(unread), pc.load_baseline(path))

    def test_writing_replaces_only_the_worlds_checked(self):
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, 'baseline.json')
            pc.write_baseline(path, [self.result(51, 'floating'), self.result(22, 'sunk')], {51, 22})
            pc.write_baseline(path, [], {51})
            self.assertEqual({k[1] for k in pc.load_baseline(path)}, {22})

    def test_the_baseline_holds_only_our_unit_ids_and_verdicts(self):
        path = os.path.join(HERE, 'baseline.json')
        if not os.path.exists(path):
            self.skipTest('no baseline.json yet')
        for f in json.load(open(path))['findings']:
            self.assertEqual(set(f), {'source', 'world', 'creature', 'position', 'verdict'}, f)
            self.assertIn(f['verdict'], (set(pc.VERDICTS) | {'unknown'}) - {'fine'}, f)


class Controls(unittest.TestCase):
    def test_the_control_file_holds_only_our_positions_and_verdicts(self):
        doc = json.load(open(os.path.join(HERE, 'controls.json')))
        for c in doc['controls']:
            self.assertEqual(set(c) - {'world', 'creature', 'label', 'position', 'expect'}, set(), c['label'])
            self.assertIn(c['expect'], pc.VERDICTS, c['label'])

    @unittest.skipUnless(os.environ.get('WILDSTAR_CLIENT_INDEX'), 'needs build 16042 (WILDSTAR_CLIENT_INDEX)')
    def test_every_control_point_comes_out_as_listed(self):
        from geometry import Geometry
        controls = json.load(open(os.path.join(HERE, 'controls.json')))['controls']
        with Geometry(os.environ['WILDSTAR_CLIENT_INDEX']) as geo:
            runs = pc.run_controls(geo, controls, {c['world'] for c in controls}, {})
        wrong = ['%s: expected %s, got %s (%s)' % (c['label'], c['expect'], c['verdict'], c['why'])
                 for _, cs in runs.values() for c in cs if not c['passed']]
        self.assertEqual(wrong, [])


if __name__ == '__main__':
    unittest.main()
