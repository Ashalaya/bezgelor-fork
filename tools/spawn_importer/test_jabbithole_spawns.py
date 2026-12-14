"""Tests for jabbithole_spawns.py.

    python3 -I -m unittest discover -s tools/spawn_importer
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jabbithole_spawns as js  # noqa: E402


def candidate(cid, **kw):
    c = {"id": cid, "factionId": 7, "creationTypeEnum": 0, "looks_veteran": False, "level_matches_jh": True,
         "display_infos": [{"displayInfoId": cid * 10, "weight": 1}]}
    c.update(kw)
    return c


class Places(unittest.TestCase):
    def test_a_pack_becomes_one_spawn_on_its_busiest_sighting(self):
        # The centre and four sightings 4.5 m round it (more than 5 m from each other): the centre is taken.
        pack = [(100.0, 0.0, 100.0), (104.5, 0.0, 100.0), (95.5, 0.0, 100.0), (100.0, 0.0, 104.5),
                (100.0, 0.0, 95.5)]
        self.assertEqual(js.places(pack, 25.0), [(100.0, 0.0, 100.0)])

    def test_packs_further_apart_than_the_spacing_each_get_a_spawn(self):
        pts = [(0.0, 0.0, 0.0), (1.0, 0.0, 0.0), (40.0, 0.0, 0.0)]
        self.assertEqual(sorted(js.places(pts, 25.0)), [(0.0, 0.0, 0.0), (40.0, 0.0, 0.0)])

    def test_a_single_sighting_is_a_spawn(self):
        self.assertEqual(js.places([(5.0, -900.5, 5.0)], 25.0), [(5.0, -900.5, 5.0)])


class Choose(unittest.TestCase):
    def test_the_veteran_twin_is_not_taken(self):
        jh = {"creature_type": "NonPlayer"}
        self.assertEqual(js.choose([candidate(1, looks_veteran=True), candidate(2)], jh)["id"], 2)

    def test_the_row_whose_levels_match_comes_first(self):
        jh = {"creature_type": "NonPlayer"}
        self.assertEqual(js.choose([candidate(1, level_matches_jh=False), candidate(2)], jh)["id"], 2)

    def test_the_creation_type_follows_the_archive_type(self):
        jh = {"creature_type": "Simple"}
        self.assertEqual(js.choose([candidate(1), candidate(2, creationTypeEnum=10)], jh)["id"], 2)


class Build(unittest.TestCase):
    def extract(self, **jh):
        row = {"id": "9", "name": "Sand Runt", "creature_type": "NonPlayer", "public_event_creatures_count": "0"}
        row.update(jh)
        return {
            "jh_creatures": [row],
            "creature2": [{"jh_id": 9, "candidates": [candidate(500)]}],
            "sightings": [
                {"location_type": "Creature", "location_id": 9, "x": 10, "y": -900, "z": 20,
                 "bounds_zone_id": 24, "last_seen_in": "7"},
                {"location_type": "Creature", "location_id": 9, "x": 3000, "y": -900, "z": 20,
                 "bounds_zone_id": None, "last_seen_in": "7"},
                {"location_type": "Creature", "location_id": 9, "x": 500, "y": -900, "z": 20,
                 "bounds_zone_id": 24, "last_seen_in": "3"},
            ],
        }

    def test_a_sighting_becomes_a_spawn_half_a_metre_lower(self):
        zone, skipped = js.build(self.extract())
        [spawn] = zone["creature_spawns"]
        self.assertEqual(spawn["creature_id"], 500)
        self.assertEqual(spawn["position"], [10.0, -900.5, 20.0])
        self.assertEqual(spawn["display_info"], 5000)
        self.assertEqual((spawn["faction1"], spawn["faction2"]), (7, 7))
        self.assertEqual(zone["world_id"], 1421)
        self.assertEqual(skipped, [])

    def test_what_a_script_brought_is_left_out(self):
        zone, skipped = js.build(self.extract(name="Summoned Razortail"))
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual(skipped[0]["creature_id"], 500)

    def test_a_public_event_unit_is_left_out(self):
        zone, skipped = js.build(self.extract(public_event_creatures_count="2"))
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual(skipped[0]["reason"], "public event unit")

    def test_a_gathering_node_is_an_object_spawn(self):
        ex = self.extract(creature_type="Harvest")
        ex["creature2"][0]["candidates"] = [candidate(600, creationTypeEnum=5)]
        zone, _ = js.build(ex)
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual([(s["creature_id"], s["entity_type"]) for s in zone["object_spawns"]], [(600, 5)])


if __name__ == "__main__":
    unittest.main()
