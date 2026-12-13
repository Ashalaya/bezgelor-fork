"""The fixed First Strike Mine crossing, with synthetic and local archive checks."""

import os
import unittest
from unittest.mock import patch

import numpy as np

import mine
from explorer_door import PROP_ID
from mine import CHAMBER_SIDE, MINE_SIDE
from walk import Body


TRIANGLE = np.array([[[0., 0., 0.], [1., 0., 0.], [0., 1., 0.]]])
IDENTITY = (1, (0, 0, 0), (0, 0, 0, 1))


class MineTest(unittest.TestCase):
    def test_dressing_transform_precedes_area_transform(self):
        turn = (0, 0.5**0.5, 0, 0.5**0.5)
        faces = mine._placed(TRIANGLE, (2, (1, 0, 1), turn), (3, (10, 20, 30), turn))
        np.testing.assert_allclose(faces, [[[13, 20, 27], [7, 20, 27], [13, 26, 27]]])

    def test_uncertain_rotation_near_the_middle_cannot_be_ignored(self):
        middle = np.mean([MINE_SIDE, CHAMBER_SIDE], axis=0)
        bad = (0, 1.25, 0, 0)
        layout = (2, middle, (0, 0, 0, 1))
        # The raw rotation can extend further than a normalized rotation.
        # Ignore altitude and include the outer layout scale and body corners.
        for z in (0, 2, 2.4):
            with self.assertRaisesRegex(ValueError, "uncertain"):
                mine._placed(TRIANGLE, (1, (0, 20, z), bad), layout)
        self.assertIsNone(mine._placed(TRIANGLE, (1, (0, 20, 3), bad), layout))
        with self.assertRaisesRegex(ValueError, "invalid"):
            mine._placed(TRIANGLE, (float("nan"), middle, bad), IDENTITY)

    def test_bounds_apply_to_plans_and_traces_in_both_directions(self):
        a, b = MINE_SIDE, CHAMBER_SIDE
        scene = mine._Corridor(TRIANGLE, [1], (3919, -1046, -3851), (3938.5, -1042, -3843.5))
        off = np.mean([a, b], axis=0) + [0, 0, .1]
        for path in ([a, off, b], [b, off, a], [a, a + np.array([.1, 0, 0])]):
            self.assertEqual(scene.check(path).reason, "outside mine crossing")
            result, points = scene.project([p[::2] for p in path], start_y=path[0][1])
            self.assertEqual((result.status, result.reason, points), ("unknown", "outside mine crossing", []))
        self.assertEqual(scene.check([a, b], Body(radius=.51)).reason, "outside mine crossing")

    @patch("mine.unpack.Index")
    def test_wrong_build_cannot_be_used(self, index):
        index.return_value.build = 16041
        with self.assertRaisesRegex(ValueError, "16042"):
            mine.corridor("fake.index")

    @unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "set WILDSTAR_CLIENT_INDEX for build 16042")
    def test_local_mine_with_both_floors_rock_piles_and_settled_door(self):
        index = os.environ["WILDSTAR_CLIENT_INDEX"]
        shut, lowered = mine.corridor(index)
        for scene in (shut, lowered):
            self.assertTrue({-1, -2, 1044, 1046, 1048, PROP_ID}.issubset(scene.ids))
        for a, b in ((MINE_SIDE, CHAMBER_SIDE), (CHAMBER_SIDE, MINE_SIDE)):
            for scene in (shut, lowered):
                xz = scene.check([a[::2], b[::2]], start_y=a[1])
                xyz = scene.check([a, b])
                for result in (xz, xyz):
                    if scene is shut:
                        self.assertEqual((result.status, result.reason, result.source),
                                         ("blocked", "body", PROP_ID))
                        self.assertGreater(np.linalg.norm(np.subtract(a, result.position)), 1)
                    else:
                        self.assertEqual(result.status, "clear")
                        np.testing.assert_allclose(result.position, b, atol=1e-5, rtol=0)
        with patch("mine._INVENTORY", "changed"):
            with self.assertRaisesRegex(ValueError, "changed"):
                mine.corridor(index)
