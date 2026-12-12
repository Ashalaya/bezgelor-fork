"""Small, synthetic walking scenes. No extracted files or server required."""

import math
import unittest

import numpy as np

from walk import Body, Scene


def floor(x0=-8, x1=8, y=0, rise=0):
    a, b = (x0, y, -6), (x0, y, 6)
    c, d = (x1, y + rise, 6), (x1, y + rise, -6)
    return [[a, b, c], [a, c, d]]


def wall(x):
    return [[(x, 0, -2), (x, 0, 2), (x, 4, 0)]]


def scene(*parts):
    faces = [face for part in parts for face in part]
    ids = [i for i, part in enumerate(parts, 1) for _ in part]
    return Scene(faces, ids, (-8, -2, -6), (8, 8, 6))


class WalkTest(unittest.TestCase):
    def test_projection_only_returns_complete_grounded_plans(self):
        plan = [(-2, 0), (0, 0), (2, 0)]
        ramp = floor(-2, 2, rise=1)
        result, points = scene(ramp).project(plan, start_y=0)
        self.assertEqual(result.status, "clear")
        self.assertEqual(points[0], [-2, 0, 0])
        self.assertEqual(points[-1], [2, 1, 0])
        self.assertGreater(len(points), len(plan))
        result, points = scene(ramp, wall(1)).project(plan, start_y=0)
        self.assertEqual((result.status, points), ("blocked", []))

    def test_first_body_hit_in_walk_order_on_both_sides_of_a_tile_boundary(self):
        world = scene(floor(), wall(4.01), wall(-0.05))
        for direction, expected in ((1, 3), (-1, 2)):
            path = [(-6 * direction, 0), (-5 * direction, 0), (6 * direction, 0)]
            hit = world.check(path, start_y=0)
            self.assertEqual((hit.status, hit.reason, hit.leg, hit.source), ("blocked", "body", 1, expected))

    def test_thin_wall_between_support_samples(self):
        world = scene(floor(), wall(0.047))
        for path in ([(-1, 0), (1, 0)], [(1, 0), (-1, 0)]):
            self.assertEqual(world.check(path, Body(radius=0.01), start_y=0).reason, "body")

    def test_missing_floor_and_outside_coverage_never_pass(self):
        world = scene(floor(x1=-1), floor(x0=1))
        self.assertEqual(world.check([(-2, 0), (2, 0)], start_y=0).status, "unknown")
        for endpoint in ((-7.9, 0), (1e20, 0), (-3, -5.9)):
            self.assertEqual(world.check([(-2, 0), endpoint], start_y=0).status, "unknown")

    def test_step_up_and_down(self):
        world = scene(floor(x1=0), floor(x0=0, y=0.55))
        for a, b, h in [(-2, 2, 0), (2, -2, 0.55)]:
            route = [(a, 0), (b, 0)]
            self.assertEqual(world.check(route, start_y=h).status, "clear")
            self.assertEqual(world.check(route, Body(step=0.50), start_y=h).status, "blocked")

    def test_step_limit_survives_float32_round_trip(self):
        world = scene(floor(x1=0), floor(x0=0, y=np.float32(0.60)))
        self.assertEqual(world.check([(-1, 0), (1, 0)], start_y=0).status, "clear")

    def test_short_bevel_between_treads_is_one_step_across_tiles_and_legs(self):
        world = scene(floor(x1=-0.2), floor(-0.2, 0.2, rise=0.47), floor(x0=0.2, y=0.47))
        path = [(-1, 0), (0, 0), (1, 0)]
        for route, height in [(path, 0), (path[::-1], 0.47)]:
            self.assertEqual(world.check(route, start_y=height).status, "clear")
        self.assertNotEqual(world.check(path[:2], start_y=0).status, "clear")
        self.assertNotEqual(world.check(path[1:], start_y=0.24).status, "clear")

    def test_bevel_cannot_chain_into_a_steep_climb_or_span_empty_space(self):
        tall = scene(floor(x1=-0.2), floor(-0.2, 0, rise=0.36),
                     floor(0, 0.2, y=0.36, rise=0.36), floor(x0=0.2, y=0.72))
        gap = scene(floor(x1=-0.2), floor(-0.2, -0.1, rise=0.15), floor(x0=0.2, y=0.15))
        for world in (tall, gap):
            self.assertNotEqual(world.check([(-1, 0), (0, 0), (1, 0)], start_y=0).status, "clear")

    def test_ramp_starting_on_top_of_a_step(self):
        world = scene(floor(x1=0), floor(0, 2, y=0.54, rise=1.12))
        path = [(-1, 0), (1, 0)]
        for route, height in [(path, 0), (path[::-1], 1.1)]:
            self.assertEqual(world.check(route, start_y=height).status, "clear")
            self.assertNotEqual(world.check(route, Body(step=0.5), start_y=height).status, "clear")
        self.assertEqual(world.check([(-1, 0, 0), (1, 0, 0)]).status, "blocked")

    def test_trace_interpolation_at_the_edge_of_a_step(self):
        world = scene(floor(x1=0), floor(0, 2, y=0.54, rise=1.12))
        path = [(-0.9, 0, 0), (1, 1.5, 0)]
        for route in (path, path[::-1]):
            self.assertEqual(world.check(route).status, "clear")
        flat = scene(floor())
        self.assertEqual(flat.check([(-1, 0, 0), (0, 0.7, 0)]).reason, "trace off floor")

    def test_overlapping_floors_and_low_ceiling(self):
        world = scene(floor(), floor(y=3))
        for y in (0, 3):
            result = world.check([(-5, 0), (5, 0)], start_y=y)
            self.assertEqual((result.status, result.position[1]), ("clear", y))
        self.assertEqual(world.check([(0, 1), (0, 1)], Body(height=3.1), start_y=0).reason, "body")

    def test_ramp_following_and_trace_disagreement(self):
        world = scene(floor(-4, 4, rise=4))
        route = [(-3, 0), (3, 0)]
        result = world.check(route, start_y=0.5)
        self.assertEqual((result.status, result.position), ("clear", (3, 3.5, 0)))
        self.assertEqual(world.check(route, Body(slope=20), start_y=0.5).status, "unknown")
        self.assertEqual(world.check([(-3, 0.5, 0), (3, 3.5, 0)]).status, "clear")
        self.assertEqual(world.check([(-3, 0.5, 0), (3, 0.5, 0)]).reason, "body")
        self.assertEqual(world.check([(3, 3.5, 0), (-3, 3.5, 0)]).reason, "trace off floor")

    def test_interpolation_through_steps_cannot_buy_clearance(self):
        ceiling = floor(x0=-0.1, x1=0.1, y=1.85)
        barrier = [[(-0.1, 0, -2), (-0.1, 0, 2), (-0.1, 0.8, 0)]]
        for change, obstacle in ((-0.55, ceiling), (0.55, barrier)):
            world = scene(floor(x1=1.5), floor(x0=1.5, y=change), obstacle)
            result = world.check([(-2, 0, 0), (2, change, 0)])
            self.assertEqual((result.status, result.reason, result.source), ("blocked", "body", 3))

    def test_slope_limit_is_inclusive(self):
        world = scene(floor(-1, 1, rise=2))
        self.assertEqual(world.check([(-0.5, 0), (0.5, 0)], start_y=0.5).status, "clear")
        stepped = scene(floor(x1=0), floor(0, 5, y=0.5, rise=5))
        self.assertEqual(stepped.check([(-1, 0), (5, 0)], start_y=0).status, "clear")

    def test_invalid_input(self):
        world = scene(floor())
        for route in ([], [[1, 2, 3]], [(1, 2), (3, 4)], [(0, 0, 0), (1, math.nan, 0)]):
            with self.assertRaises(ValueError):
                world.check(route)
        with self.assertRaises(ValueError):
            Body(height=0.4)
        with self.assertRaises(ValueError):
            Body(step=np.nan)
        with self.assertRaises(ValueError):
            scene(floor(y=math.inf))
