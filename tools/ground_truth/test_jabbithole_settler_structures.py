"""Tests for jabbithole_settler_structures.py.

    python3 -I tools/ground_truth/test_jabbithole_settler_structures.py
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jabbithole_settler_structures as s  # noqa: E402


class Kinds(unittest.TestCase):
    def test_a_group_is_of_its_narrowest_kind(self):
        self.assertEqual(s.kind("Small Vendor Discount Small Vendor Price Discount - Settler"), "discount")
        self.assertEqual(s.kind("Quartermaster Merchant - Settler Improvemnt - JGP - Tier 1"), "vendor")
        self.assertEqual(s.kind("Grim to Gallow Taxi Taxi - Settler Improvemnt  - JGP - Tier 1"), "taxi")

    def test_a_vendbot_is_not_a_vendor_in_person(self):
        kinds = s.families("Buy-O-Matic Vendbot Settler Template - Improvement - Buy-O-Matic Bot Vendor")
        self.assertIn("vendbot", kinds)
        self.assertNotIn("vendor", kinds)


class Tiers(unittest.TestCase):
    def test_a_tract_is_not_a_tier(self):
        # "Algoroc T1" is the zone's first tract; the row names no improvement tier.
        self.assertEqual(s.tier_rank("Quartermaster Dorne - Settler Imp - Algoroc T1 - JGP", 1), 1)

    def test_the_row_naming_the_tier_comes_first(self):
        creatures = {
            35745: {"description": "Quartermaster Dorne - Settler Imp - Quatermaster Vendor - Algoroc T1 - JGP"},
            52446: {"description": "Quartermaster Dorne - Tier 2 - Settler Imp - Quatermaster Vendor - Algoroc T1 - JGP"},
        }
        depot = "Pikefall Exp - Algoroc T1 - Settler Depot - JGP"
        self.assertEqual(s.pick_row({35745, 52446}, creatures, 0, depot), 35745)
        self.assertEqual(s.pick_row({35745, 52446}, creatures, 1, depot), 52446)

    def test_of_untiered_rows_the_depots_zone_wins(self):
        creatures = {
            43630: {"description": "Exile Rifleman - Farside T1 - Settler - JGP"},
            14226: {"description": "Exile Rifleman - Algoroc T2 - Settler - JGP"},
        }
        depot = "Tactical Aid Depot - Tremor Ridge - Algoroc T1 - JGP"
        self.assertEqual(s.pick_row({43630, 14226}, creatures, 0, depot), 14226)


class DisplaySpells(unittest.TestCase):
    @staticmethod
    def tier(group, *creatures):
        return {"group_id": group, "tier": 0, "units": [{"creature_id": c} for c in creatures]}

    def test_a_spell_all_of_whose_tiers_were_one_unit_names_it(self):
        found = [self.tier(1, 18838), self.tier(2, 18838), self.tier(3, 18838)]
        display = {(1, 0): 40755, (2, 0): 40755, (3, 0): 40755}
        self.assertEqual(s.agreed(found, display, {40755: "Bank Box"}),
                         [{"display_spell": 40755, "description": "Bank Box", "creature_id": 18838, "tiers": 3}])

    def test_disagreement_too_few_tiers_or_several_units_name_nothing(self):
        display = {(g, 0): 40746 for g in range(1, 5)}
        self.assertEqual(s.agreed([self.tier(1, 5), self.tier(2, 5), self.tier(3, 6)], display, {}), [])
        self.assertEqual(s.agreed([self.tier(1, 5), self.tier(2, 5)], display, {}), [])
        self.assertEqual(s.agreed([self.tier(g, 5, 6) for g in (1, 2, 3)], display, {}), [])


class Names(unittest.TestCase):
    def test_the_plural_form_is_not_part_of_the_name(self):
        self.assertEqual(s.name_of("Settler Mailbox{p:Settler Mailboxes}"), "Settler Mailbox")


if __name__ == "__main__":
    unittest.main()
