"""Synthetic pack contents. The tests never need a client installation."""

import struct
import unittest
from unittest.mock import patch

import numpy as np

import exolab

# Unit right triangle in the XY plane.
TRIANGLE = struct.pack("<9f", 0, 0, 0, 1, 0, 0, 0, 1, 0)


def sector():
    header = bytearray(0x1B0)
    struct.pack_into("<4sI", header, 0, b"FEDS", 30)
    struct.pack_into("<8Q", header, 0x38, 3, 0, 0, 0, 6, 36, 2, 60)
    return header + TRIANGLE + struct.pack("<6I2H", 0, 1, 2, 2, 1, 0, 1, 0x108)


def model(states=2, index=2):
    header = bytearray(0x630 + 0x40 * states)
    struct.pack_into("<4sI", header, 0, b"LDOM", 100)
    struct.pack_into("<QQ", header, 0x490, states, 0)
    struct.pack_into("<4Q", header, 0x630 + 0x10, 3, 0, 3, 36)
    return header + TRIANGLE + struct.pack("<3I", 0, 1, index)


def lab():
    area = bytearray(12 + 0x68)
    struct.pack_into("<4sII", area, 0, b"pORP", 4 + 0x68, 1)
    struct.pack_into("<II", area, 12 + 0x5C, 2993623, 6)
    struct.pack_into("<8f", area, 12 + 0x1C, 1, 0, 0, 0, 1, 0, 0, 0)
    dressing = bytearray(0x30 + 0x80)
    struct.pack_into("<III", dressing, 0, 6, 0, 1)
    struct.pack_into("<I", dressing, 0x30, 70)
    struct.pack_into("<f", dressing, 0x30 + 0x30, 2)
    struct.pack_into("<3f", dressing, 0x30 + 0x40, 1, 2, 3)
    # Quarter turn around the +Y axis.
    struct.pack_into("<4f", dressing, 0x30 + 0x50, 0, 0.5**0.5, 0, 0.5**0.5)
    dressing += "Props\\Test.m3\0".encode("utf-16le")
    files = {exolab.AREA: area, exolab.DRESSING: dressing, "props/test.m3": model()}
    for name in exolab.SECTORS:
        files[f"{exolab.LAB}.sector_interior_{name}.i3"] = sector()
    return files


class ExolabTest(unittest.TestCase):
    def test_assembly_filters_boundaries_and_transforms_first_state(self):
        faces, sources = exolab._load(lab().__getitem__)
        self.assertEqual(faces.dtype, np.float64)
        self.assertEqual(sources.dtype, np.int64)
        self.assertEqual(faces.shape, (6, 3, 3))
        np.testing.assert_array_equal(sources, [-1, -2, -3, -4, -5, 70])
        np.testing.assert_array_equal(faces[0], [[0, 0, 0], [1, 0, 0], [0, 1, 0]])
        np.testing.assert_allclose(faces[-1], [[1, 2, 3], [1, 2, 1], [1, 4, 3]], atol=1e-6)

    def test_empty_effect_mesh_is_distinct_from_a_broken_model(self):
        effect = model(states=1)
        struct.pack_into("<4Q", effect, 0x630 + 0x10, 0, 0, 0, 0)
        self.assertIsNone(exolab._prop(effect))
        for broken in (model(index=3), model()[:-2], b"bad"):
            with self.assertRaises(ValueError):
                exolab._prop(broken)

    def test_unknown_transform_or_model_path_invalidates_map(self):
        files = lab()
        struct.pack_into("<f", files[exolab.AREA], 12 + 0x1C, 2)
        with self.assertRaisesRegex(ValueError, "placement"):
            exolab._load(files.__getitem__)
        files = lab()
        files[exolab.DRESSING] = files[exolab.DRESSING][:-2]
        with self.assertRaisesRegex(ValueError, "model path"):
            exolab._load(files.__getitem__)

    @patch("exolab.unpack.Index")
    def test_wrong_build_or_absent_map_fails_closed(self, index):
        index.return_value.build = 1
        with self.assertRaisesRegex(ValueError, "16042"):
            exolab.load("missing.index")
        index.return_value.build = 16042
        index.return_value.entries = []
        with patch("exolab.unpack.ArchiveData") as archive:
            with self.assertRaisesRegex(ValueError, "missing geometry"):
                exolab.load("missing.index")
            archive.return_value.close.assert_called_once()
