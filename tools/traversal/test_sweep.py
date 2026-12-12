import unittest

import numpy as np

from sweep import hits


def sweep(faces, start=(-3, 0, 0), end=(3, 0, 0)):
    return hits(
        np.asarray(faces, dtype=float),
        np.broadcast_to(start, (len(faces), 3)).astype(float),
        np.broadcast_to(end, (len(faces), 3)).astype(float),
        radius=0.5,
        step=0.6,
        height=2,
    ).tolist()


class SweepTest(unittest.TestCase):
    def test_thin_wall_midway_and_off_to_the_side(self):
        wall = np.array([[0, 0, -1], [0, 0, 1], [0, 3, 0]])
        self.assertEqual(sweep([wall, wall + [0, 0, 3], wall[::-1]]), [True, False, True])

    def test_one_segment_per_triangle(self):
        wall = np.array([[0, 0, -1], [0, 0, 1], [0, 3, 0]], dtype=float)
        starts = np.array([[-3, 0, -4], [-3, 0, 3], [3, 0, 0]], dtype=float)
        ends = np.array([[3, 0, 0], [3, 0, -3], [-3, 0, 0]], dtype=float)
        actual = hits(np.stack([wall] * 3), starts, ends, 0.5, 0.6, 2)
        self.assertEqual(actual.tolist(), [False, True, True])

    def test_overhang_and_riser_grazing(self):
        slab = np.array([[-1, 0, -1], [1, 0, -1], [0, 0, 1]])
        faces = [slab + [0, y, 0] for y in (0, 0.6, 0.61, 1.99, 2, 3)]
        self.assertEqual(sweep(faces), [False, False, True, True, False, False])

    def test_stationary_body_includes_shoulder_width(self):
        wall = np.array([[-1, 0, 0], [1, 0, 0], [0, 3, 0]])
        faces = [wall + [0, 0, z] for z in (0.49, 0.5)]
        self.assertEqual(sweep(faces, (0, 0, 0), (0, 0, 0)), [True, False])

    def test_diagonal_passes_around_wall_inside_swept_bounds(self):
        wall = np.array([[0, 0, -0.1], [0, 0, 0.1], [0, 3, 0]])
        faces = [wall, wall + [0, 0, 1.8]]
        self.assertEqual(sweep(faces, (-3, 0, -3), (3, 0, 3)), [True, False])

    def test_triangle_bounds_overlap_but_corner_is_clear(self):
        corner = np.array([[0, 1, 1.2], [1.2, 1, 0], [1.2, 1, 1.2]])
        self.assertEqual(sweep([corner], (0, 0, 0), (0, 0, 0)), [False])

    def test_ramp_floor_and_parallel_ceiling_in_both_directions(self):
        floor = np.array([[-3, 0, -1], [-3, 0, 1], [3, 3, 0]])
        faces = [floor + [0, y, 0] for y in (0, 2.1, 2.3)]
        a, b = (-3, 0, 0), (3, 3, 0)
        self.assertEqual(sweep(faces, a, b), [False, True, False])
        self.assertEqual(sweep(faces, b, a), [False, True, False])

    def test_empty_candidates(self):
        self.assertEqual(sweep(np.empty((0, 3, 3))), [])
