#!/usr/bin/env python3
"""Rage Logic (shiphand, world 1627, public events 213 and 214): Level 1.

    python3 -I tools/research/shiphand_rage_logic.py

Writes apps/bezgelor_data/priv/data/instances/rage-logic.json and the entries of events 213 and 214 in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give two events in one world: 213 "Choose a Vehicle" on the bridge of the Positron, the
group's ship, and 214 the assault on asteroid DU-23, its Ragebot factory and Axiom's control room (the creature descriptions say `W1627`). Where each
creature stood and the order of the steps are ours.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, write_definition, wl, facing, ring, off, lerp, ids, N, V, T, VET_OVERRIDE, open_world_portals
import shiphand_kits as K  # noqa: E402
from expedition_door_props import RAGE_LOGIC_DOORS, INFESTATION_DOOR, rage_logic_door_basis  # noqa: E402

VET_OVERRIDE.update({32323: 69094, 32322: 69095, 32302: 69096, 32324: 69097, 32303: 69098, 32326: 69099, 32325: 69100, 32368: 69101, 32370: 69102,
                     43273: 69103, 43276: 69104, 43284: 69105, 43827: 69106, 44232: 69107, 43879: 69179})

EV = 214
LOBBY = 213
b = Build('rage-logic', 'Rage Logic', 1627, 'Map/ShiphandRageLogic', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 1627 and r['worldZoneId']}),
          matching_maps=[75, 82, 118], level_n=28, level_v=50, entry_level=27, extra_events=[LOBBY],
          level_basis='reference: MatchingGameType 61 "Expeditions - 27+" (derived); the archived Jabbithole pages give the Ragebots levels 28 to 29 (Overseerbot 29, Rage Driller 28)',
          entrance_wl=24958, entrance_basis='NF world DB Instance/Expedition/Rage Logic.sql: map_entrance (mapId 1627, team 0, WorldLocation2 24958), on the bridge of the Positron',
          doc_basis='the PublicEventObjective rows of events 213 and 214, WorldLocation2 of world 1627, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140803144713/http://www.jabbithole.com/public-events/shiphand-rage-logic-214 and .../shiphand-rage-logic-213 (event pages)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, scale with the group)',
    'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (guide arrows added to objectives that were missing them)',
]
b.portals = open_world_portals({32244}, 'the door "Transport to the Positron" of the quest givers')

START = wl(24756)
CENTER = wl(24963)
THRUSTERS = [49058, 49059, 49060]
SURFACE_SITES = [49729, 45226, 45227, 45228, 25045, 49649]
FACTORY_SITES = [38286, 45935, 45936, 45937, 45938, 45939, 45940, 49518]
MACHINE_SITES = [45935, 45936, 45937, 45938, 45939, 45940]
RELAY = wl(37124)
TELEPORTER = wl(24994)
AXIOM_AT = wl(24962)
ARRIVAL = 49650

# Phase 0: the vehicles on the Positron (event 213). Phase 1: the asteroid's surface, which comes in when event 214 starts.
for k, cid in enumerate((32249, 43809, 43810)):
    p = off(wl(24890), 6.0 * (k - 1), 0.0)
    b.add(0, cid, p, 0.0, basis='Objective 781 "Choose a Vehicle to use for your assault" (event 213, at WorldLocation2 24890 r27, TargetGroup 3820) (derived); Creature2 %d "%s" ("OBJ 781 - Vehicle", derived); three speeders side by side on the Positron\'s deck is a guess' % (cid, cname(cid)), prov='guess')

# The map's doors (issue 1251): a door unit bound to each door prop (expedition_door_props.py), open from the start.
for prop, pos, yaw in RAGE_LOGIC_DOORS:
    s = b.add(0, INFESTATION_DOOR, pos, yaw, basis=rage_logic_door_basis(prop), prov='derived', name='Shiphand Door', faction=219,
              entity_type=4, display=24764)
    s['active_prop_id'] = prop
    s['open'] = True

SURFACE_MIX = [32302, 32302, 32302, 32325, 43273, 43276, 43284, 32324, 43276]
for a in SURFACE_SITES:
    center = wl(a)
    for cid, p in zip(SURFACE_MIX, ring(center, 7.0, len(SURFACE_MIX))):
        b.add(1, cid, p, facing(p, center), basis='Objective 783 "Obliterate the Ragebots defending the asteroid" (50, Script, at WorldLocation2 24963 r180) (derived); the Ragebots are Creature2 %d "%s" (faction 233, level 28-29: derived); '
              'nine on each of six unreferenced anchors of the asteroid (nothing in the tables says where they stood) is a guess' % (cid, cname(cid)))
for k, p in enumerate(ring(CENTER, 45.0, 6)):
    b.add(1, 43827, p, facing(p, CENTER), basis='Objective 1493 "Obliterate the Rage Scanners observing the asteroid" (6, optional, at WorldLocation2 24963) (derived); Creature2 43827 "Ragebot Scanner" (faction 233, level 28-29: derived); six round the centre of the asteroid is a guess')
for a in THRUSTERS:
    b.add(1, 32365, wl(a), 0.0, basis='Objective 784 "Destroy the asteroid\'s Engines" (3, TargetGroup 3770 = Creature2 32365 "Asteroid Thruster") (derived); one on each of the three widely spaced unreferenced anchors 49058, 49059, 49060 (r5) is a guess')
b.add(1, 32270, off(START, 8.0, 0.0), 0.0, basis='Creature2 32270 "Axiom\'s Log" (JOURNAL, W1627): flavour at the landing, a guess')

# Phase 2 (active:786): the Ragebot factory.
kinds = [(44528, MACHINE_SITES[0]), (44528, MACHINE_SITES[1]), (32422, MACHINE_SITES[2]), (32422, MACHINE_SITES[3]), (32423, MACHINE_SITES[4]), (32423, MACHINE_SITES[5])]
for cid, a in kinds:
    b.add(2, cid, wl(a), 0.0, basis='Objective 787 "Disable the Ragebot factory" (6, TargetGroup 3774 = Creature2 44528 Rage Transmitter / 32422 Generator / 32423 Assembly Station) (derived); six machines, two of each kind, on the six round Rage Factory anchors (45935-45940, r6-8) is a guess')
FACTORY_MIX = [32302, 43273, 43276, 43284, 32324, 32302]
for k, a in enumerate(FACTORY_SITES[:4]):
    center = wl(a)
    for cid, p in zip(FACTORY_MIX, ring(center, 6.0, len(FACTORY_MIX))):
        b.add(2, cid, p, facing(p, center), basis='Objective 789 "Take out the Ragebots defending the factory" (20, KillEventUnit) (derived); Creature2 %d "%s" (faction 233: derived); six on each of four anchors of the factory floor is a guess' % (cid, cname(cid)))
for k in range(10):
    a = FACTORY_SITES[4 + k % 4]
    p = ring(wl(a), 5.0, 10)[k]
    b.add(2, 32323, p, facing(p, wl(a)), basis='Objective 788 "Restore sanity to the infected Freebots" (10, Script) (derived); Creature2 32323 "Infected Freebot" ("Aggressor Bot", faction 233, level 29: derived); ten on the factory anchors is a guess')
for k in range(3):
    p = ring(wl(49883), 40.0, 3)[k]
    b.add(2, 32325, p, facing(p, wl(49883)), basis='Objective 1496 "Hack Rage Drillers to turn them against the Ragebots" (3, optional, at WorldLocation2 49883 r200) (derived); Creature2 32325 "Ragebot Driller" (faction 234, level 28: derived); three round the anchor is a guess')
for k in range(3):
    p = ring(wl(FACTORY_SITES[0]), 25.0, 3)[k]
    b.add(2, 44232, p, facing(p, wl(FACTORY_SITES[0])), basis='Objective 1499 "Kill the Overseerbots simultaneously" (optional) (derived); Creature2 44232 "Overseerbot" ("Optional objective", faction 233, level 29: derived); three spread across the factory is a guess')
b.add(2, 32420, RELAY, 0.0, basis='Objective 1529 "Hack the Rage Logic Signal Relay" (TargetGroup 6210 = Creature2 32420) at WorldLocation2 37124 (derived)', prov='derived')
b.add(2, 32410, TELEPORTER, 0.0, basis='Objective 790 "Enter the Server Room beneath the Ragebot Factory via the Teleporter"; Creature2 32410 "Teleport to Axiom" (derived); beside the relay, on the unreferenced anchor 24994 (guess)')

# Phase 3 (succeeded:790): Axiom's control room.
b.add(3, 32326, AXIOM_AT, facing(AXIOM_AT, wl(ARRIVAL)), basis='Objective 791 "Destroy Axiom" (TargetGroup 6143, flags 0x2000010: completes the event) (derived); Creature2 32326 "Axiom" (Exile Warbot - Boss, difficulty 5, level 28: derived); at WorldLocation2 24962, the far end of the control room (guess)',
      prov='derived', role='boss', encounter='axiom')
for k, p in enumerate(ring(AXIOM_AT, 14.0, 4)):
    b.add(3, 43879, p, facing(p, AXIOM_AT), basis='Creature2 43879 "Trash Crawler" ("Axiom Boss Add", faction 219 neutral at the row: derived); four round Axiom is a guess', prov='guess')

# -- the events ---------------------------------------------------------------------------------------------------------------
LOBBY_DEF = (definition(
    LOBBY, 'Rage Logic: the Positron (shiphand, world 1627)',
    'designed. The one objective, 781 "Choose a Vehicle", is the client table (derived); choosing a speeder (activating one of the three Speeder units, Creature2 32249 / 43809 / 43810) ends the event and the map script starts event 214 on the asteroid '
    'and takes the group there (guess: no source says how the retail mission moved from the Positron to the asteroid; the two events and their two areas, 1250,9,-1789 and -297,-709,-35, are the tables\')',
    [[781]], {781: {'activate': [32249, 43809, 43810]}}, [], bonus=[], counts={781: 1}))
SEQ = [[783], [784], [786], [787, 789, 788], [1529], [790], [5107], [791]]
CREDIT = {
    783: {'kill': [32302, 32303, 32324, 32325, 43273, 43276, 43284, 43827, 32370, 69096, 69098, 69097, 69100, 69103, 69104, 69105, 69106, 69102]},
    789: {'kill': [32302, 32324, 43273, 43276, 43284, 32370, 69096, 69097, 69103, 69104, 69105, 69102]},
    788: {'kill': [32323, 69094]},
    1493: {'kill': [43827, 69106]},
    1496: {'activate': [32325, 69100]},
    1499: {'kill': [44232, 69107]},
    791: {'kill': [32326, 69099]},
}
PHASE_ON = [{'phase': 1, 'on': 'start'}, {'phase': 2, 'on': 'active:786'}, {'phase': 3, 'on': 'succeeded:790'}]
b.definition = definition(
    EV, 'Rage Logic (shiphand, world 1627)',
    'designed. The 17 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); the order (the asteroid\'s Ragebots, the three thrusters, the factory\'s entrance, the factory, the signal relay, the teleporter, '
    'Axiom\'s control room, Axiom) follows the objective texts, the quest directions (790: 2345, 791: 514) and the map\'s geography (the surface, the Rage Factory 2361, Axiom\'s Control Room 2362) (guess). The hoverbike objective 4688 (ram 100 Ragebots) and the '
    'broadcast transmitter 4691 (a veteran boss) are not built; the gold medal needs the scanners, the hacked drillers, the Overseerbots and the 25 minute timer 4704',
    SEQ, CREDIT, PHASE_ON, bonus=[1493, 1496, 1499, 4704], hold=[],
    enter=[], counts={783: 50, 789: 20, 788: 10, 1493: 6, 1496: 3, 1499: 3, 5107: 1, 790: 1},
    extra={'locations': {'790': 24994}})

# -- the encounters -------------------------------------------------------------------------------------------------------------
b.encounters = [
    K.boss('axiom', 'Axiom', 791, ids(32326), 'axiom-96', None, level=28,
           notes='The Exile Warbot that took over the Positron\'s sister ship; his adds are Trash Crawlers (Creature2 43879).'),
]
TRASH = [(32302, 'ragebot-swarmer-96'), (43273, 'ragebot-enforcer-96'), (43276, 'rage-scrapper-96'), (43284, 'rage-picker-96'), (32324, 'ragebot-exterminator-96'),
         (32325, 'ragebot-driller-96'), (43827, 'ragebot-scanner-94'), (44232, 'overseerbot-94'), (32323, 'infected-freebot-96'), (32322, 'rage-defender-96')]
b.trash = [K.trash('t_%d' % cid, cname(cid), ids(cid), slug, level=28) for cid, slug in TRASH if slug in K.J.ABIL]

b.notes = [
    'Rage Logic is a shiphand (renamed expedition by the 2015 Reloaded patch). Matching maps 75 (normal), 82 (veteran), 118 (Prime); entered through the group finder, the Transport to the Positron door of the quest givers, or !instance enter 1627.',
    'The mission has two public events in one world: 213 on the Positron (choose a vehicle), 214 on asteroid DU-23. The map script starts 213 on load and, when it ends, starts 214 and takes the group to the asteroid (designed).',
    'Not built: the speeders as vehicles with weapons (Spell4 43402 Chain Gun, 43615 Plasma Thrower, 43699 Rail Gun, 43766 EMP, 35861 Rocket Barrage), ramming Ragebots (4688), the broadcast transmitter (4691, a veteran boss), the fire and electric hazards of the factory, the pressure valves, the thrusters\' explosions, the cinematics.',
]

b.extra['shiphand'] = {
    'start_event': LOBBY,
    'events': {str(LOBBY): {'on_success': {'start': EV, 'teleport': 24756}}},
    'teleports': {'3': ARRIVAL},
    'provenance': 'guess',
    'basis': ('The mission has two events in one world (213 on the Positron, 214 on the asteroid) and no source says how the retail mission moved from one to the other: the map script starts 213 on load, and when it succeeds starts 214 and takes the group to '
              'WorldLocation2 24756 (event 214\'s own location, derived). The teleporter of the factory (Creature2 32410 "Teleport to Axiom", Spell4 35942 "W1627 - Enter Boss Room") takes the group to WorldLocation2 49650, the first anchor of Axiom\'s Control Room (derived), when objective 790 succeeds (phase 3)'),
}


if __name__ == '__main__':
    write_definition(LOBBY_DEF)
    b.write()
