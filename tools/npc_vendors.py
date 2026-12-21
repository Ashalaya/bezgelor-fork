#!/usr/bin/env python3
"""Which creatures are vendors, and of what kind (`apps/bezgelor_data/priv/data/npc_vendors.json`).

The client has no vendor list: a vendor is a creature whose Creature2 row names a
merchant affiliation (Creature2.creature2AffiliationId -> Creature2Affiliation),
and what it sells is our own classification of that affiliation. So the file is a
guess by affiliation, as `docs/design/designed-values.md` says; it decides which
creatures get the vendor interaction flag.

The mapping below (affiliation id -> `vendor_type`) is ours, not the client's: the
affiliation's title says what the creature is ("<Weapon Vendor>"), but the slug the
server files it under is a designed value. Every creature of a mapped affiliation is
a vendor; the file lists them by creature id.

An affiliation the mapping does not name is still a vendor when the client marks it as
a reputation vendor: its minimap marker is MiniMapMarker `VendorReputation`, or its
overhead icon is the reputation vendor's (`UI_CRB_Overhead_A_Vendor_Reputation.m3`).
Its creatures are filed as `reputation` (issue 366: Merchant Holdster, Fenan Sunstrider
and the other faction merchants of the levelling zones had no shop).

A creature the affiliation map does not name can still be a vendor by our design
(`DESIGNED_VENDORS`): the Winterfest ColdCash vendor (72585), which sells the holiday goods the
client prices in ColdCash.

The name is the creature's own text (Creature2.localizedTextIdName): the record keeps
its id (`name_text_id`) and `BezgelorData.Names.name(:creature, creature_id)` resolves
it from the extracted tables when the server loads. The affiliation name is likewise
that row's title (`affiliation_id`).

    python3 -I tools/npc_vendors.py [--client-db DIR] [--out FILE] [--check]

`--check` exits 1 when the committed file would change.
"""
import argparse
import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE / 'tbl_extractor'))
DATA = ROOT / 'apps' / 'bezgelor_data' / 'priv' / 'data'
# The unpacked client tables: $WILDSTAR_DATA/DB, else $XDG_DATA_HOME/bezgelor/client-data/DB
# (the convention of the other generators; see AGENTS.md, "Machine-local configuration").
DATA_HOME = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local' / 'share') / 'bezgelor'
DEFAULT_DB = Path(os.environ['WILDSTAR_DATA']) / 'DB' if os.environ.get('WILDSTAR_DATA') \
    else DATA_HOME / 'client-data' / 'DB'
OUT = DATA / 'npc_vendors.json'

# Creature2Affiliation id -> the vendor_type the server files it under (ours; see the module doc).
AFFILIATION_VENDOR_TYPE = {
    2: 'arcane_armor', 3: 'tech_armor', 4: 'weapons', 5: 'ranged_weapons',
    6: 'tradeskill_goods', 9: 'arcane_weapons', 13: 'quartermaster', 14: 'general_goods',
    30: 'cooking_trainer', 31: 'artisan_trainer', 33: 'fishing_trainer',
    39: 'master_techsmith', 62: 'quartermaster', 71: 'cooking_materials', 73: 'mounts',
    89: 'master_distiller', 95: 'arcane_armor', 96: 'tech_armor', 97: 'weapons', 99: 'weapons',
    117: 'settler', 136: 'armor', 137: 'potions', 138: 'augmentations', 157: 'consumables',
    171: 'murkmire_rep', 236: 'corporate', 244: 'nexus_outfitters', 326: 'farming_trainer',
    327: 'banker', 350: 'melee_weapons', 351: 'shields', 352: 'dred_surplus', 358: 'dreadmoor_rep',
    369: 'banker', 370: 'auctioneer', 371: 'commodity_broker', 373: 'costumes', 377: 'heavy_armor',
    379: 'farside_rep', 380: 'whitevale_rep', 396: 'trophies', 397: 'bartender', 398: 'dyes',
    401: 'specialty_goods', 402: 'light_medium_armor', 404: 'renown', 405: 'guild_bank',
    406: 'pvp_general', 407: 'pvp_leveling', 408: 'amps', 415: 'elder_gems', 421: 'pvp_costumes',
    422: 'pvp_seasonal', 445: 'shady_dealer', 455: 'ability_trainer', 458: 'aegis',
    459: 'ellevar_rep', 467: 'credd_exchange', 469: 'universal_rep', 478: 'cooking_trainer',
    482: 'stylist', 493: 'path_lost_found', 502: 'shades_eve', 506: 'rented_mounts',
    510: 'tailor_supplies', 511: 'armorer_supplies', 512: 'technologist_supplies',
    513: 'weaponsmith_supplies', 516: 'tradeskill_research', 517: 'exile_rep', 518: 'primal_pattern',
    519: 'mount_imports', 520: 'mount_flair', 521: 'hoverboard_imports', 522: 'hoverboard_flair',
    523: 'amp_imports', 526: 'pvp_recruiter', 527: 'glory', 528: 'triploon', 530: 'advanced_gear',
    534: 'harvest', 537: 'rep_exchange', 542: 'dyes', 543: 'tradeskill_goods', 545: 'quartermaster', 548: 'deradune_rep',
    552: 'cooking_trainer', 553: 'architect_supplies', 554: 'bartender', 559: 'companion_pets',
    572: 'fortune', 573: 'rune_exchange', 574: 'master_craftsman', 582: 'event_reward',
    585: 'mod_token', 587: 'runic_fragment', 595: 'chase', 603: 'soulfrost', 604: 'deadmans',
    606: 'imprints', 607: 'shiny', 610: 'shared_realm_bank',
}

# Creatures that are vendors by our design, where the client's affiliation map does not file them as
# one (`creature id -> vendor_type`). The one entry: the Winterfest ColdCash vendor, the Holiday
# Merchandise Salesbot (72585). Its Creature2 affiliation is the Protostar one (82), shared with
# quest givers and scenery, so mapping the affiliation would make 217 creatures vendors; its name
# says "Vendor - Winterfest Items" and the client prices 67 holiday goods in ColdCash
# (Item2VendorPrice). What it sells is designed (`designed_vendor_stock.json`), so the type is
# `cold_cash`, whose generated list is empty (tools/vendor_inventory_generator.py).
DESIGNED_VENDORS = {
    72585: 'cold_cash',
}

BUY_PRICE_MULTIPLIER = 1.0
SELL_PRICE_MULTIPLIER = 0.25

# The client's marks of a reputation vendor (MiniMapMarker.luaName; Creature2Affiliation.overheadIconAssetPath).
REPUTATION_MARKER = 'VendorReputation'
REPUTATION_ICON = 'UI_CRB_Overhead_A_Vendor_Reputation.m3'


def reputation_affiliations(db_dir):
    """The affiliation ids the client marks as reputation vendors and the mapping does not name."""
    from tbl_extractor import TblExtractor

    markers = {m['ID'] for m in TblExtractor(str(Path(db_dir) / 'MiniMapMarker.tbl')).extract()
               if m['luaName'] == REPUTATION_MARKER}
    affiliations = TblExtractor(str(Path(db_dir) / 'Creature2Affiliation.tbl')).extract()
    return {a['ID'] for a in affiliations
            if a['ID'] not in AFFILIATION_VENDOR_TYPE
            and (a['miniMapMarkerId'] in markers
                 or a['overheadIconAssetPath'].replace('\\', '/').rsplit('/', 1)[-1] == REPUTATION_ICON)}


def existing_ids(path):
    """creature id -> the vendor id the committed file gives it (empty when there is no file)."""
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return {r['creature_id']: r['id'] for r in json.load(f)['npc_vendors']}


def build(db_dir, previous=None):
    """`previous` keeps the ids the committed file gives its vendors: other files name a vendor by
    its id (vendor_stock.json), so a new vendor takes the next free id instead of shifting the rest."""
    from tbl_extractor import TblExtractor

    previous = previous or {}
    next_id = max(previous.values(), default=0) + 1
    creatures = TblExtractor(str(Path(db_dir) / 'Creature2.tbl')).extract()
    reputation = reputation_affiliations(db_dir)
    vendors = []
    for c in sorted(creatures, key=lambda r: r['ID']):
        affiliation = c.get('creature2AffiliationId')
        vendor_type = DESIGNED_VENDORS.get(c['ID']) or AFFILIATION_VENDOR_TYPE.get(affiliation) \
            or ('reputation' if affiliation in reputation else None)
        if vendor_type is None:
            continue
        vendor_id = previous.get(c['ID'])
        if vendor_id is None:
            vendor_id = next_id
            next_id += 1
        vendors.append({
            'id': vendor_id,
            'creature_id': c['ID'],
            'vendor_type': vendor_type,
            'affiliation_id': c['creature2AffiliationId'],
            'name_text_id': c['localizedTextIdName'],
            'buy_price_multiplier': BUY_PRICE_MULTIPLIER,
            'sell_price_multiplier': SELL_PRICE_MULTIPLIER,
        })
    return {'npc_vendors': vendors}


def render(db_dir, previous=None):
    return json.dumps(build(db_dir, previous), indent=2) + '\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--client-db', default=str(DEFAULT_DB), help='directory of client .tbl files')
    ap.add_argument('--out', default=str(OUT))
    ap.add_argument('--check', action='store_true', help='exit 1 when the output would change')
    args = ap.parse_args()

    text = render(args.client_db, existing_ids(args.out))
    if args.check:
        current = open(args.out).read() if os.path.exists(args.out) else ''
        if current != text:
            print('stale: %s (run python3 -I tools/npc_vendors.py)' % os.path.relpath(args.out, ROOT))
            return 1
        print('npc vendors are up to date')
        return 0

    with open(args.out, 'w') as f:
        f.write(text)
    print('wrote %s (%d vendors)' % (os.path.relpath(args.out, ROOT), len(json.loads(text)['npc_vendors'])))
    return 0


if __name__ == '__main__':
    sys.exit(main())
