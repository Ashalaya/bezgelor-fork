"""Synthetic Explorer Door files and an optional local archive check."""

import os
import struct
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import numpy as np

import explorer_door as door


def area(uid=door.PROP_ID, scale=2, path=door.MODEL):
    props = bytearray(4 + 0x68)
    struct.pack_into("<I", props, 0, 1)
    struct.pack_into("<I", props, 4 + 0x14, len(props))
    struct.pack_into("<8f", props, 4 + 0x1C, scale, 0, 0.5**0.5, 0, 0.5**0.5, 1, 2, 3)
    struct.pack_into("<I", props, 4 + 0x5C, uid)
    props += (path.upper().replace("/", "\\") + "\0").encode("utf-16le")
    # A matching string in unrelated terrain must be ignored.
    return b"aera\0\0\0\0KNHC\x04\0\0\0pORPpORP" + struct.pack("<I", len(props)) + props


def model(count=2, last_index=2):
    header = bytearray(0x630 + 2 * 0x40)
    struct.pack_into("<4sI", header, 0, b"LDOM", 100)
    struct.pack_into("<QQ", header, 0x490, count, 0)
    arrays = bytearray()
    for i, y in enumerate((0, -2)):
        struct.pack_into("<4Q", header, 0x640 + i * 0x40, 3, len(arrays), 3, len(arrays) + 36)
        arrays += struct.pack("<9f3I", 0, y, 0, 1, y, 0, 0, y + 1, 0, 0, 1, last_index if i else 2)
    return header + arrays


class DoorTest(unittest.TestCase):
    def test_both_states_use_the_same_area_scale_rotation_and_translation(self):
        first, second = door._states(model(), door._placement(area()))
        np.testing.assert_allclose(first, [[[1, 2, 3], [1, 2, 1], [1, 4, 3]]], atol=1e-6)
        np.testing.assert_allclose(second, first - [0, 4, 0])

    def test_placement_must_be_unique_complete_and_match_the_door(self):
        for data in (area(uid=1), area()[:-1], area() + area()[8:], area(path="other.m3"), b"bad"):
            with self.assertRaises(ValueError):
                door._placement(data)
        for scale in (0, float("nan")):
            with self.assertRaisesRegex(ValueError, "transform"):
                door._states(model(), door._placement(area(scale=scale)))

    def test_invalid_second_state_cannot_leave_a_single_usable_mesh(self):
        for data in (model(count=1), model(count=3), model(last_index=3), model()[:-1],
                     model()[:0x650], b"LDOMe" + model()[5:]):
            with self.assertRaises(ValueError):
                door._states(data, door._placement(area()))

    @patch("explorer_door.unpack.Index")
    def test_expected_build_and_entries_are_required(self, index):
        index.return_value.build = 1
        with self.assertRaisesRegex(ValueError, "16042"):
            door.load_states("fake.index")
        index.return_value.build = 16042
        index.return_value.entries = []
        with self.assertRaisesRegex(ValueError, "missing"):
            door.load_states("fake.index")
        index.return_value.entries = [SimpleNamespace(path=door.AREA, sha1=bytes(20))]
        with self.assertRaisesRegex(ValueError, "changed"):
            door.load_states("fake.index")

    @unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "set WILDSTAR_CLIENT_INDEX for build 16042")
    def test_installed_rock_moves_below_the_mine_passage(self):
        first, second = door.load_states(os.environ["WILDSTAR_CLIENT_INDEX"])
        self.assertEqual(first.shape, (324, 3, 3))
        self.assertEqual(first.dtype, np.float64)
        np.testing.assert_allclose(second, first - [0, 46.074, 0], atol=0.001, rtol=0)
        np.testing.assert_allclose(first.min(axis=(0, 1)), [3908.782, -1055.904, -3862.112],
                                   atol=0.001, rtol=0)
        self.assertAlmostEqual(second[:, :, 1].max(), -1044.725, places=3)
