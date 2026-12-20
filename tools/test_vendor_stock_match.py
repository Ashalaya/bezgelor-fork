#!/usr/bin/env python3
"""
Tests for how a vendor of ours gets a list from Jabbithole's database (tools/ground_truth/jabbithole_dump_vendors.py
`pick`) and how the generator writes it (tools/vendor_inventory_generator.py). Needs no dump and no client data.
Run:

    python3 -I tools/test_vendor_stock_match.py
"""
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE / 'ground_truth'))
import jabbithole_dump_vendors as dump  # noqa: E402
import vendor_inventory_generator as gen  # noqa: E402


def vendor(jid, world):
    return {'id': str(jid), 'worldid': str(world), 'slug': 'v-%d' % jid}


def rows(*item_ids):
    return [{'id': str(n), 'game_id_item': str(i)} for n, i in enumerate(item_ids, 1)]


# The three Tech-Totems every Jabbithole "Settler Tech-Totem Vendor" sold.
TOTEMS = (14724, 14726, 14727)


class Pick(unittest.TestCase):
    def test_the_one_vendor_of_the_name_in_its_spawn_world(self):
        cands = [vendor(1, 22), vendor(2, 51)]
        stock = {'1': rows(1), '2': rows(2)}
        self.assertEqual(dump.pick(cands, {51}, 2, stock), (cands[1], 'world'))

    def test_a_unique_name_with_no_spawn_takes_the_one_vendor(self):
        cands = [vendor(7, 22)]
        self.assertEqual(dump.pick(cands, set(), 1, {'7': rows(5)}), (cands[0], 'name'))

    def test_a_settler_vendor_takes_the_list_all_vendors_of_its_name_sold(self):
        # Put up beside a depot by the server: no captured spawn, and six vendors of ours share the name,
        # so neither the world nor the name picks one; all ten Jabbithole vendors sold the same three items.
        cands = [vendor(jid, 1061) for jid in (26556, 1490, 5474, 8379)]
        stock = {c['id']: rows(*TOTEMS) for c in cands}
        stock['5474'] = rows(14727, 14724, 14726)  # the same items in another order
        picked, match = dump.pick(cands, set(), 6, stock)
        self.assertEqual(match, 'stock')
        self.assertEqual(picked['id'], '1490', 'the lowest Jabbithole id')

    def test_vendors_of_one_name_with_different_lists_give_none(self):
        # "Armor Vendbot": 12, 12 and 19 items, so which one is ours cannot be told.
        cands = [vendor(1, 22), vendor(2, 51)]
        stock = {'1': rows(1, 2), '2': rows(1, 2, 3)}
        self.assertIsNone(dump.pick(cands, set(), 2, stock))

    def test_no_vendor_of_the_name_gives_none(self):
        self.assertIsNone(dump.pick([], set(), 1, {}))

    def test_a_world_match_wins_over_the_stock_rule(self):
        cands = [vendor(1, 22), vendor(2, 51)]
        stock = {'1': rows(*TOTEMS), '2': rows(*TOTEMS)}
        self.assertEqual(dump.pick(cands, {22}, 3, stock), (cands[0], 'world'))


class Generator(unittest.TestCase):
    def rec(self, match):
        return {'name': 'Settler Tech-Totem Vendor', 'jabbithole_id': 1490, 'jabbithole_slug': 'v-1490',
                'world': 1061, 'match': match, 'vendors': 10, 'items': [[i, 20] for i in TOTEMS]}

    def test_a_stock_match_is_derived_and_its_basis_says_so(self):
        items_by_id = {i: {'id': i} for i in TOTEMS}
        out, dropped = gen.database_from_dump([{'creature_id': 25931}], {'25931': self.rec('stock')}, items_by_id)
        provenance, basis, items = out[25931]
        self.assertEqual(dropped, 0)
        self.assertEqual(provenance, 'derived')
        self.assertTrue(basis.startswith(gen.DATABASE_BASIS))
        self.assertIn('matched by stock', basis)
        self.assertIn('10 vendors', basis)
        self.assertNotIn('http', basis)
        self.assertEqual([i['item_id'] for i in items], list(TOTEMS))
        self.assertEqual({i['retail_price_copper'] for i in items}, {20})

    def test_a_world_match_stays_reference(self):
        out, _ = gen.database_from_dump([{'creature_id': 1}], {'1': self.rec('world')}, {i: {} for i in TOTEMS})
        self.assertEqual(out[1][0], 'reference')
        self.assertIn('matched by world', out[1][1])

    def test_a_committed_derived_database_record_is_kept_without_the_dump(self):
        doc = {'vendor_stock': [
            {'creature_id': 25931, 'provenance': 'derived', 'basis': gen.DATABASE_BASIS + ' ... matched by stock',
             'items': [{'item_id': 14724}]},
            {'creature_id': 38259, 'provenance': 'reference', 'basis': gen.DATABASE_BASIS + ' ... matched by world',
             'items': []},
            {'creature_id': 312, 'provenance': 'reference', 'basis': 'Archived Jabbithole vendor page', 'items': []},
            {'creature_id': 999, 'provenance': 'derived', 'basis': 'The stock of X from the NexusForever world',
             'items': []},
        ]}
        kept = gen.database_from_stock(doc)
        self.assertEqual(sorted(kept), [25931, 38259])
        self.assertEqual(kept[25931][0], 'derived')
        self.assertEqual(kept[38259][0], 'reference')


if __name__ == '__main__':
    unittest.main()
