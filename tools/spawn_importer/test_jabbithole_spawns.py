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

    def test_a_gathering_event_unit_is_left_out(self):
        # A Wurm Tunnel (35379) seen where a wurm was killed: the server opens it, it is no spawn.
        ex = self.extract(name="Wurm Tunnel")
        ex["creature2"][0]["candidates"] = [candidate(35379)]
        zone, skipped = js.build(ex)
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual(skipped[0]["creature_id"], 35379)
        self.assertTrue(skipped[0]["reason"].startswith("gathering event unit"))

    def test_a_gathering_node_is_an_object_spawn(self):
        ex = self.extract(creature_type="Harvest")
        ex["creature2"][0]["candidates"] = [candidate(600, creationTypeEnum=5)]
        zone, _ = js.build(ex)
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual([(s["creature_id"], s["entity_type"]) for s in zone["object_spawns"]], [(600, 5)])


if __name__ == "__main__":
    unittest.main()


class Sides(unittest.TestCase):
    """A unit with a Dominion and an Exile row of one name stands as the row of the camp it is seen in (#2639)."""

    def sighting(self, jh_id, x, z):
        return {"location_type": "Creature", "location_id": jh_id, "x": x, "y": -900, "z": z,
                "bounds_zone_id": 24, "last_seen_in": "7"}

    def extract(self):
        rows = [{"id": "1", "name": "Scanbot", "creature_type": "NonPlayer", "public_event_creatures_count": "0"},
                {"id": "2", "name": "Exile Guard", "creature_type": "NonPlayer", "public_event_creatures_count": "0"},
                {"id": "3", "name": "Dominion Guard", "creature_type": "NonPlayer",
                 "public_event_creatures_count": "0"}]
        return {
            "jh_creatures": rows,
            "creature2": [
                {"jh_id": 1, "candidates": [candidate(62315, factionId=170), candidate(62316, factionId=171),
                                            candidate(13111, factionId=219, level_matches_jh=False)]},
                {"jh_id": 2, "candidates": [candidate(56487, factionId=171)]},
                {"jh_id": 3, "candidates": [candidate(56488, factionId=170)]},
            ],
            # an Exile camp at x 0 and a Dominion camp at x 1000, a scanbot in each and one far from both
            "sightings": [self.sighting(2, 0, 0), self.sighting(3, 1000, 0), self.sighting(1, 20, 10),
                          self.sighting(1, 1010, 30), self.sighting(1, 5000, 0)],
        }

    def test_each_camp_gets_its_own_side_s_row(self):
        zone, _ = js.build(self.extract(), world_id=2997, zone_name="Crimson Badlands")
        by_x = {s["position"][0]: (s["creature_id"], s["faction1"]) for s in zone["creature_spawns"]}
        self.assertEqual(by_x[20.0], (62316, 171))
        self.assertEqual(by_x[1010.0], (62315, 170))

    def test_far_from_any_camp_the_row_stays_the_one_chosen(self):
        zone, _ = js.build(self.extract(), world_id=2997, zone_name="Crimson Badlands")
        self.assertIn((5000.0, 62315), [(s["position"][0], s["creature_id"]) for s in zone["creature_spawns"]])

    def test_a_row_of_one_side_only_has_no_twin(self):
        jh = {"creature_type": "NonPlayer"}
        self.assertIsNone(js.side_twins([candidate(56487, factionId=171)], candidate(56487, factionId=171), jh))


class Worlds(unittest.TestCase):
    def zone(self, world_id, n):
        return {"world_id": world_id, "zone_name": str(world_id), "creature_spawns": [{"id": n}],
                "resource_spawns": [], "object_spawns": []}

    def test_a_run_replaces_its_world_and_keeps_the_others(self):
        doc = {"zone_spawns": [self.zone(1421, 1), self.zone(2979, 1)],
               "skipped": [{"jh_id": 1, "reason": "x"}, {"jh_id": 2, "reason": "y", "world_id": 2979}]}
        zones, skipped = js.merge(doc, self.zone(2979, 2), [{"jh_id": 3, "reason": "z", "world_id": 2979}])
        self.assertEqual([(z["world_id"], z["creature_spawns"][0]["id"]) for z in zones], [(1421, 1), (2979, 2)])
        self.assertEqual([e["jh_id"] for e in skipped], [1, 3])

    def test_a_new_world_is_added_in_order(self):
        zones, _ = js.merge({"zone_spawns": [self.zone(2979, 1)], "skipped": []}, self.zone(1421, 1), [])
        self.assertEqual([z["world_id"] for z in zones], [1421, 2979])

    def test_another_world_s_left_out_entries_name_it(self):
        self.assertEqual(js.tag({"jh_id": 1}, 2979), {"jh_id": 1, "world_id": 2979})
        self.assertEqual(js.tag({"jh_id": 1}, 1421), {"jh_id": 1})

    def test_the_quests_of_the_world_placed_choose_the_row(self):
        extract = {"jh_creatures": [{"id": "5", "name": "Guard", "creature_type": "NonPlayer"}],
                   "creature2": [{"jh_id": 5, "candidates": [candidate(1), candidate(2)]}],
                   "quest_creatures": [{"creature2_id": 2, "role": "giver", "quest_id": 9}],
                   "sightings": [{"location_type": "Creature", "location_id": 5, "x": 1, "y": -900, "z": 1,
                                  "bounds_zone_id": 4197, "last_seen_in": "7"}]}
        zone, _ = js.build(extract, world_id=2979, zone_name="Star-Comm Basin")
        self.assertEqual((zone["world_id"], zone["creature_spawns"][0]["creature_id"]), (2979, 2))
