#!/usr/bin/env python3
"""Infestation (shiphand, world 1232, public event 95): Level 1.

    python3 -I tools/research/shiphand_infestation.py

Writes apps/bezgelor_data/priv/data/instances/infestation.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give the event's 12 objectives, the creatures (`W1232`, `Shiphand Infestation`) and the 66
anchors of the Blue Sparrow (the players' ship) and the X-82 Cargo Ship (Cargo Dock, Cargo Bay, Medical Hallway, Medical Bay); the archived Jabbithole
pages give levels, health and abilities. Where each creature stood and the order of the first steps are ours.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, facing, ring, off, lerp, ids, N, V, T, VET_OVERRIDE, open_world_portals
import shiphand_kits as K  # noqa: E402
from expedition_door_props import INFESTATION_DOORS, INFESTATION_DOOR, INFESTATION_DOOR_BASIS  # noqa: E402

VET_OVERRIDE.update({22669: 69018, 26833: 69019, 36505: 69020, 36506: 69021, 53820: 69023, 36852: 69089, 41722: 69022, 22670: 0, 23837: 0})

EV = 95
b = Build('infestation', 'Infestation', 1232, 'Map/ShiphandInfestation', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 1232 and r['worldZoneId']}),
          matching_maps=[74, 81, 117], level_n=20, level_v=50, entry_level=19,
          level_basis='reference: MatchingGameType 60 "Expeditions - 19+" (derived); the archived Jabbithole pages give the creatures levels 19 to 21 (Cyclopean Parasite level 21, '
                      'Lumbering Parasite 20-21, Contaminated Shiphand 19) and the veteran rows are level 50',
          entrance_wl=49654, entrance_basis='NF world DB Instance/Expedition/Infestation.sql: map_entrance (mapId 1232, team 0, WorldLocation2 15568 "or maybe 49654"); 15568 is not in the client table of this world, 49654 is (0, -499.9, 11.5) on the Blue Sparrow',
          doc_basis='the 12 PublicEventObjective rows of event 95, WorldLocation2 of world 1232, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140804035723/http://www.jabbithole.com/public-events/shiphand-infestation-95 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, 15 to 45 minutes, scale with the group)',
    'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (the final medbay holdout boss of the veteran version always spawns)',
]
b.portals = open_world_portals({22988, 36831}, 'the doors "Transport to Blue Sparrow" of the Galeras and Auroria quests')

# -- places -------------------------------------------------------------------------------------------------------------------
VENTS = [33178, 33177, 33179]                       # unreferenced anchors along the Blue Sparrow
CONTAINERS = [29049, 29082, 29086, 29088, 29089, 29091]   # Cargo Bay
BREACHES = [33169, 49449, 33173, 49450, 33167, 33168]     # the Cargo Dock and the near end of the Cargo Bay
BAY = wl(49445)                                       # Cargo Bay centre (r53)
HALL = [16461, 33171, 49418, 45841, 49451, 33166]     # Medical Hallway
MEDBAY = [29168, 32901, 49452, 49507, 49512, 49513, 49514, 49534, 49535, 49804]
HOLDOUT = wl(16400)
BOSS_AT = wl(32902)


def pack(phase, anchor, kinds, radius, basis, prov='guess'):
    center = wl(anchor) if isinstance(anchor, int) else anchor
    for cid, p in zip(kinds, ring(center, radius, len(kinds))):
        b.add(phase, cid, p, facing(p, center), basis=basis, prov=prov)


# Phase 0 (the Blue Sparrow and the cargo bay).
for a in VENTS:
    b.add(0, 22493, wl(a), 0.0, basis='Objective 228 "Close the ship vents on the Blue Sparrow" (3, TargetGroup 2324 = Creature2 22493 "Vent") (derived); a vent on the unreferenced Blue Sparrow anchor %d is a guess' % a)
for a in CONTAINERS:
    b.add(0, 69877, wl(a), 0.0, basis='Objective 4699 "Tag valuable cargo scattered around the ship" (6, TargetGroup 12593 = Creature2 69877 "Cargo Container") (derived); a container on the unreferenced Cargo Bay anchor %d is a guess' % a)
for k, a in enumerate((33170, 50724)):
    b.add(0, 22778, wl(a), 0.0, basis='Creature2 22778 "Dead Shiphand" (W1232: "Shiphand Corpse") on the Blue Sparrow: flavour, a guess')
# The map's doors (issue 1240): a door unit bound to each door prop on the event's way (expedition_door_props.py), open.
for prop, pos, yaw in INFESTATION_DOORS:
    s = b.add(0, INFESTATION_DOOR, pos, yaw, basis=INFESTATION_DOOR_BASIS % prop, prov='derived', name='Shiphand Door', faction=219,
              entity_type=4, display=24764)
    s['active_prop_id'] = prop
    s['open'] = True

# Phase 1 (active:1007): the hull breaches and the shiphands they trapped.
for a in BREACHES:
    b.add(1, 36844, wl(a), 0.0, basis='Objective 1007 "Seal Hull Breaches aboard the X-82 Cargo Ship" (6, TargetGroup 4516 = Creature2 36844 "Hull Breach") (derived); a breach on the unreferenced Cargo Dock / Cargo Bay anchor %d is a guess' % a)
for a in BREACHES[:3]:
    p = off(wl(a), 2.5, 2.5)
    b.add(1, 36852, p, 0.0, basis='Objective 1006 "Rescue the Shiphands from Hull Breaches" (derived); Creature2 36852 "Hull Breach Victim" (faction 843, level 18-19: derived) beside a breach is a guess')
pack(1, 33173, [22670] * 4, 4.0, 'Creature2 22670 "Virulent Parasite" (faction 849, "Horde", level 19-20: derived), the horde of the cargo ship; a pack at the Cargo Dock is a guess')
pack(1, 33167, [22670] * 4, 4.0, 'Creature2 22670 "Virulent Parasite" (faction 849, "Horde", level 19-20: derived); a pack in the Cargo Bay is a guess')
pack(1, 33168, [36505, 36505, 22670], 3.5, 'Creature2 36505 "Scuttling Shredder" (faction 218, level 20-21: derived) and 22670 Virulent Parasite; a pack in the Cargo Bay is a guess')

# Phase 2 (active:229): Lumbering Parasites in the cargo bay.
pack(2, BAY, [22669] * 4, 11.0, 'Objective 229 "Kill Lumbering Parasites aboard the X-82 Cargo Ship" (Exterminate; Creature2 22669 "Lumbering Parasite", faction 218, level 21-22, difficulty 4: derived); four round the centre of the Cargo Bay (anchor 49445, r53) is a guess')
pack(2, 32908, [22670] * 3, 3.5, 'Creature2 22670 Virulent Parasite; a pack in the Cargo Bay is a guess')

# Phase 3 (active:230): the medical supplies in the hallway, the contaminated shiphands.
b.add(3, 22489, wl(45841), 0.0, basis='Objective 230 "Find Medical Supplies aboard the X-82 Cargo Ship" (TargetGroup 2323 = Creature2 22489 "Medical Supplies") (derived); on the Medical Hallway anchor 45841 (r5) is a guess')
for a in HALL[:3]:
    b.add(3, 22864, off(wl(a), 2.0, 0.0), 0.0, basis='Creature2 22864 "Medical Supply Carton" (W1232): flavour beside the supplies, a guess')
for k, a in enumerate(HALL[:4]):
    b.add(3, 23837, off(wl(a), -2.0, 2.0), 0.0, basis='Objective 231 "Use medicine to heal Contaminated Shiphands" (derived; Exterminate, optional); Creature2 23837 "Contaminated Shiphand" (faction 843, level 19: derived); four along the Medical Hallway is a guess')
pack(3, 33166, [36506, 36506, 36505], 3.5, 'Creature2 36506 "Lashing Horror" / 36505 "Scuttling Shredder" (faction 218, level 20-21: derived); a pack in the Medical Hallway is a guess')
pack(3, 49451, [36506, 36506], 3.0, 'Creature2 36506 "Lashing Horror" (faction 218, level 20-21: derived); a pair in the Medical Hallway is a guess')

# Phase 4 (active:1438): the medical bay.
for k, a in enumerate(MEDBAY[:6]):
    pack(4, a, [36506, 36505, 53820][:2 + k % 2], 3.0, 'Creature2 36506 "Lashing Horror" / 36505 "Scuttling Shredder" / 53820 "Lashing Terror" (faction 218, level 20-21: derived); a pack on the unreferenced Medical Bay anchor is a guess')

# Phase 5 (active:4698): the attack on the medical bay.
b.add(5, 69871, off(HOLDOUT, 0.0, 8.0), facing(off(HOLDOUT, 0.0, 8.0), HOLDOUT), basis='Objective 4698 "Defeat the attack on medbay" (TargetGroup 12905 = Creature2 69871 "Lashing Fiend (Veteran) - Infestation Shiphand Holdout", at WorldLocation2 16400 r25) (derived); '
      'the tables hold only the veteran fiend and veteran "Lashing Spawn" (69870): the normal version has none, so the normal mission uses three Lashing Terrors as the attack (designed, guess)',
      prov='derived', role='boss', encounter='lashing_fiend', vet=69871)
b.spawns[-1]['creature_id'] = {'normal': 53820, 'veteran': 69871}
pack(5, HOLDOUT, [69870] * 5, 7.0, 'Creature2 69870 "Lashing Spawn (Veteran) - Infestation Shiphand Holdout" (faction 218, level 50: derived): the fiend\'s wave; the normal mission uses Lashing Terrors', prov='guess')
for s in b.spawns[-5:]:
    s['creature_id'] = {'normal': 53820, 'veteran': 69870}

# Phase 6 (active:1500): the Cyclopean Parasite.
b.add(6, 26833, BOSS_AT, facing(BOSS_AT, wl(16400)), basis='Objective 1500 "Kill the Cyclopean Parasite aboard the X-82 Cargo Ship" (Exterminate, flags 0x2000020; Creature2 26833, faction 845, level 21, difficulty 5: derived); in the middle of the Medical Bay (anchor 32902, r16) is a guess',
      prov='derived', role='boss', encounter='cyclopean_parasite')

# -- the event ----------------------------------------------------------------------------------------------------------------
SEQ = [[1005, 228], [1007], [229], [230], [1438], [4698], [1500]]
CREDIT = {
    229: {'kill': [22669, 41722, 69018, 69022]},
    1500: {'kill': [26833, 69019]},
    4698: {'kill': [53820, 69871, 69023]},
    231: {'activate': [23837]},
    1006: {'activate': [36852, 69089]},
}
PHASE_ON = [{'phase': 1, 'on': 'active:1007'}, {'phase': 2, 'on': 'active:229'}, {'phase': 3, 'on': 'active:230'}, {'phase': 4, 'on': 'active:1438'},
            {'phase': 5, 'on': 'active:4698'}, {'phase': 6, 'on': 'active:1500'}]
b.definition = definition(
    EV, 'Infestation (shiphand, world 1232)',
    'designed. The 12 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); no objective carries the completes-the-event flag, so the event ends when every main objective has succeeded '
    '(the rule of the client\'s event table); the order (vents and boarding, the hull breaches, the lumbering parasites, the medical supplies, the medical bay, the attack on the medbay, the Cyclopean Parasite) follows the objective texts and the '
    'ship\'s geography (the anchors run from the Blue Sparrow through the Cargo Dock, Cargo Bay and Medical Hallway to the Medical Bay) (guess). The creature that completes each objective is read from the target groups (derived) or named in credit (guess); '
    'the gold medal needs the rescue, the healing, the cargo and the 18 minute timer 4703',
    SEQ, CREDIT, PHASE_ON, bonus=[1006, 231, 4699, 4703], hold=[],
    enter=[], counts={229: 4, 231: 4, 1006: 1, 1500: 1},
    extra={'locations': {'1438': 16400}})

# -- the encounters -------------------------------------------------------------------------------------------------------------
b.encounters = [
    K.boss('cyclopean_parasite', 'Cyclopean Parasite', 1500, ids(26833), 'cyclopean-parasite-25', 'cyclopean-parasite-25-veteran', level=21,
           notes='The final boss of the cargo ship: a Dracus parasite the size of the medical bay.'),
    K.boss('lashing_fiend', 'Lashing Fiend', 4698, {'normal': 53820, 'veteran': 69871}, 'lashing-terror-25', 'lashing-fiend-25-veteran', level=21, role='miniboss',
           hp_normal=K.J.JH['lashing-terror-25'][0],
           notes='The attack on the medical bay. Retail: the veteran fiend of the holdout (Creature2 69871, no normal row); here a Lashing Terror stands in on normal (designed): its abilities and low-end health (the page pools its normal and veteran rows) are the Lashing Terror\'s, the veteran fiend\'s health is its own page\'s.',
           record_basis='Creature2 69871 Lashing Fiend (Veteran) - Infestation Shiphand Holdout; archived pages lashing-fiend-25-veteran (health) and lashing-terror-25 (abilities, normal health); 53820 Lashing Terror stands in on normal (designed)'),
]
# -- Level 2: what else the mission does ---------------------------------------------------------------------------------------------
b.extra['shiphand'] = {
    'auras': [{
        'id': 'fumes', 'points': VENTS, 'range': 12.0, 'spell': 42376, 'every_ms': 3000,
        'start': 'load', 'stop': {'event': EV, 'objective': 228, 'status': 'succeeded'},
        'provenance': 'guess',
        'basis': ('Objective 228 "Close the ship vents on the Blue Sparrow" (3) and the spells "Toxic Fumes - Sky Change" (Spell4 30461) and "Bio Contamination - Infestation" (42376: damage every second, tooltip "Inflicts around ... damage every ...s") and '
                  '"Closing Vent" (42366: a 4 s cast within 2 m) (derived); the vents leak the contamination onto whoever stands within 12 m of an open one, every 3 s, until all three are closed: how far and how often are guesses')}],
    'activate_spawns': [{
        'id': 'vent', 'creatures': [22493], 'spawn': 22670, 'count': 3, 'radius': 3.0, 'aggro': True,
        'provenance': 'guess',
        'basis': ('Closing a vent ("Closing Vent", Spell4 42366) has a single Activate effect, and no SummonCreature effect of the client names a creature of world 1232 '
                  '(derived: Spell4Effects); NexusForever\'s InfestationMapScript only runs the event, and no capture or archived page says what a closed vent does. A player recalls a few '
                  'enemies coming out of a closed vent: three Virulent Parasites (Creature2 22670, "Horde", difficulty 2, level 19-20: the weak swarm creature of this ship) come out of it '
                  'and attack (designed: how many, which and that they attack are guesses)')}],
    'waves': [{
        'id': 'medbay', 'creatures': [{'normal': 36506, 'veteran': 69870}, {'normal': 36505, 'veteran': 69870}], 'sites': [16400, 29168, 32901, 49452], 'pack': 3, 'cap': 9, 'radius': 6.0, 'every_ms': 14000, 'aggro': True,
        'start': {'event': EV, 'objective': 4698, 'status': 'active'}, 'stop': {'event': EV, 'objective': 4698, 'status': 'succeeded'},
        'provenance': 'guess',
        'basis': ('Objective 4698 "Defeat the attack on medbay" (at WorldLocation2 16400 r25) is the veteran "Infestation Shiphand Holdout": Creature2 69870 "Lashing Spawn (Veteran)" are the fiend\'s waves and the 2015-09-29 notes say "(Veteran) The final boss of the medbay holdout will always properly spawn" (reference: '
                  'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded; derived: the rows); the normal mission has no rows of its own, so Lashing Horrors and Shredders attack in packs of three every 14 s while fewer than nine stand, '
                  'until the fiend (a Lashing Terror on normal) is dead (guess)')}],
    'provenance': 'guess',
    'basis': 'The vents\' fumes and the parasites that come out of a closed vent, and the medical bay\'s waves; the rest of the mission is the event\'s own (the definition and the phases)',
}

b.trash = [
    K.trash('lumbering_parasite', 'Lumbering Parasite', ids(22669), 'lumbering-parasite-25', level=21),
    K.trash('lashing_horror', 'Lashing Horror', ids(36506), 'lashing-horror-25', level=21),
    K.trash('scuttling_shredder', 'Scuttling Shredder', ids(36505), 'scuttling-shredder-25', level=21),
]

b.notes = [
    'Infestation is a shiphand (renamed expedition by the 2015 Reloaded patch). Matching maps 74 (normal), 81 (veteran), 117 (Prime); entered through the group finder, the Transport to Blue Sparrow doors of the Galeras (Exile) and Auroria (Dominion) quests, or !instance enter 1232.',
    'The retail spawn list does not survive; creatures stand on the client\'s anchors of the Blue Sparrow and the X-82 (objective anchors and the unreferenced rows between them). The positions are guesses.',
    'Not built: the Bartlett vignette (a Lumbering Parasite kills Ensign Bartlett), the toxic fumes sky change, the explosive decompression of the hull breaches (Spell4 39978), the corrupt vending machine boss (Creature2 36472, in no objective), journals.',
]

if __name__ == '__main__':
    b.write()
