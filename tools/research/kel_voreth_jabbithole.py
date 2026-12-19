#!/usr/bin/env python3
"""Ruins of Kel Voreth: places from the retail sightings of the Jabbithole archive.

The research pass (tools/research/kel_voreth.py, docs/dungeons/ruins-of-kel-voreth.md) put the
dungeon's objects on rings around the anchors of their objectives, because no client table holds
their places. The Jabbithole addon (2014 to 2016) logged where its users saw each creature and
object: the archive's `coordinates` table keeps one row per creature and place, x, y and z in whole
metres, the height cut toward zero (so 0.5 m lower here), no rotation. Its creature ids are the
Datacube's (https://datacube.nexus/#/creatures/<id>).

This tool patches apps/bezgelor_data/priv/data/instances/ruins-of-kel-voreth.json in place (the
file has hand edits since the research pass, so kel_voreth.py is not rerun):

  * the objects of the optional objectives (forges 461, war supplies 451, data storage 456, phase
    monitors 459, monitoring stations 869) and the Eldan Phase Blasters stand on every place retail
    players saw one (sightings within 3 m are one place);
  * the journals and datacubes, the Blood Pit Announcer and the exit portal stand on their one
    sighting;
  * Grond's Bone Cages (encounter `grond`, `bone_cages`) are every place a Bone Cage was seen;
  * the trash packs stand where retail players met them (PACKS): each pack's site is a dense spot of
    its creatures' sightings; the leader stands on the most-seen place of its kind within SITE_RADIUS,
    the members on the next most-seen places of theirs (a ring of 3 m around the leader where the
    archive has too few). Sightings are where units were first seen, so pulled and patrolling units
    smear them: the site is reference, the number of members per pack follows the guides.

Input: an extract of the archive for world 1336 (made on a machine with the archive; not part of
this repository), a JSON with `creatures` (the archive's creatures rows by id, `worldid` 1336) and
`sightings` (its coordinates rows of those creatures).

    python3 -I tools/research/kel_voreth_jabbithole.py EXTRACT.json

Python 3.8+ standard library only.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DOC_PATH = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data', 'instances', 'ruins-of-kel-voreth.json')
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402

ARCHIVE = ('the retail sightings of the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole '
           'metres, the height cut toward zero, so 0.5 m lower here; no rotation)')
SAME_PLACE = 3.0
# A monitor seen more than this above its monitoring station stood on the jump puzzle's platforms, which the
# server does not build: it is set on the station's floor so that it can be used.
PLATFORM_RISE = 8.0

N = 'normal'
V = 'veteran'

# (id prefix, archive name, Creature2 normal/veteran, objective, what)
OBJECTS = [
    ('forge', 'Kel Voreth Forge', {N: 33302}, 461, 'e461 "Destroy Kel Voreth forges" (TG3903)'),
    ('supplies', 'Kel Voreth War Supplies', {N: 33334}, 451, 'e451 "Burn War Supplies" (TG3916)'),
    ('data', 'Eldan Schematic Data Storage', {N: 33155}, 456, 'e456 "Access hidden Eldan Data Storage" (TG4422)'),
    ('monitor', 'Eldan Phase Monitor', {N: 33768}, 459, 'e459 "Disable the Exo-Lab defenses" (TG4022)'),
    ('station', 'Kel Voreth Monitoring Station', {N: 33764}, 869, 'hidden e869 monitoring stations (TG4028)'),
]
BLASTER = ('blaster', 'Eldan Phase Blaster', {N: 33090, V: 33091})

# (spawn id, archive name, Creature2, what)
SINGLES = [
    ('kv-journal-sharna', "Sharna's Diary", 41248, 'JRNL - Kel Voreth - 1 - Sharna\'s Diary'),
    ('kv-journal-subjects', 'Preferred Subjects', 41249, 'JRNL - Kel Voreth - 1 - Preferred Subjects'),
    ('kv-journal-explorer', "Explorer's Log", 41250, 'JRNL - Kel Voreth - 1 - Explorer\'s Log'),
    ('kv-journal-slavemaster', 'Forging the Slavemaster', 41251, 'JRNL - Kel Voreth - 1 - Forging the Slavemaster'),
    ('kv-journal-exanite', 'The Power of Exanite', 41252, 'JRNL - Kel Voreth - 1 - Power of Exanite'),
    ('kv-datacube-games', 'DATACUBE: Ruthless Games', 58270, 'DCUBE - Kel Voreth - 1 - DATACUBE: Ruthless Games'),
    ('kv-datacube-knowledge', 'DATACUBE: Concealed Knowledge', 58271, 'DCUBE - Kel Voreth - 2 - DATACUBE: Concealed Knowledge'),
    ('kv-datacube-advancement', 'DATACUBE: Dangerous Advancement', 58272, 'DCUBE - Kel Voreth - 3 - DATACUBE: Dangerous Advancement'),
]
# Trash Creature2 (normal, veteran); slaves come in several looks, used in turn.
KV_SLAVES = [(32621, 32622), (32623, 32624), (32626, 32627), (32628, 32629), (32714, 32715)]
PIT_SLAVES = [(37119, 37120), (37121, 37122), (37123, 37124), (37125, 37126), (37127, 37128)]
TRASH = {
    'Blood Pit Gladiator': [(51068, 51069)], 'Blood Pit Slave': PIT_SLAVES,
    'Blood Pit Necromancer': [(50991, 50992)],
    'Voreth Gladiator': [(51453, 51454)], 'Kel Voreth Slave': KV_SLAVES,
    'Voreth Blinded Slaver': [(32614, 32613)],
    'Voreth Mechano Slaver': [(32547, 32549)], 'Enslaved Augmentor': [(37113, 37114)],
    'Enslaved Protector': [(37110, 37111)], 'Enslaved Probe': [(37791, 37792)],
    'Voreth Necromancer': [(51432, 51433)],
    'Voreth Darkwitch': [(32618, 32619)], 'Voreth Battlesworn': [(32555, 32556)],
    'Voreth Beastmaster': [(32606, 32607)], 'Voreth Warhound': [(32727, 32726)],
}
GUIDE = 'https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth'
SITE_RADIUS = 15.0
# (pack id, site x, z, leader, [(member, count)]): sites from the archive (reference), members per the guide.
PACKS = [
    # (the Blood Pit is not from the sightings: `pit_ring_spawns`)
    # Digsite: Scar (the Eldan ruins, Drokk).
    ('kv-ruins-1', 520, 506, 'Voreth Gladiator', [('Kel Voreth Slave', 4)]),
    ('kv-ruins-2', 460, 825, 'Voreth Gladiator', [('Kel Voreth Slave', 4)]),
    ('kv-ruins-3', 615, 609, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-4', 666, 771, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-5', 628, 799, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-6', 629, 834, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-7', 498, 435, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-8', 526, 434, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-9', 574, 925, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-10', 621, 927, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-11', 665, 585, 'Voreth Necromancer', []),
    ('kv-ruins-12', 597, 696, 'Voreth Necromancer', []),
    # The Exanite Forges (Trogun).
    ('kv-forge-1', 298, 660, 'Voreth Necromancer', []),
    ('kv-forge-2', 187, 661, 'Voreth Blinded Slaver', [('Kel Voreth Slave', 4)]),
    ('kv-forge-3', 130, 772, 'Voreth Blinded Slaver', [('Kel Voreth Slave', 4)]),
    ('kv-forge-4', 146, 930, 'Voreth Gladiator', [('Kel Voreth Slave', 4)]),
    ('kv-forge-5', 221, 747, 'Voreth Darkwitch', []),
    ('kv-forge-6', 42, 813, 'Voreth Darkwitch', []),
    ('kv-forge-7', 143, 828, 'Voreth Battlesworn', []),
    ('kv-forge-8', 67, 885, 'Voreth Battlesworn', [('Voreth Darkwitch', 1)]),
    ('kv-forge-9', 91, 908, 'Voreth Battlesworn', [('Voreth Darkwitch', 1)]),
    ('kv-forge-10', 435, 754, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
    ('kv-forge-11', 413, 676, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
    ('kv-forge-12', 272, 733, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
    ('kv-forge-13', 227, 850, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
]

# The Blood Pit before Grond (objective 445): a community tester's in-game places (/loc: x, y, z, yaw in degrees) of
# retail's ring: 6 gladiators, each fighting 3 slaves, and 4 necromancers.
PIT_GLADIATORS = [
    (195.91, -898.33, 154.59, -155.24), (252.70, -898.61, 204.60, -157.25), (263.90, -897.61, 253.72, -148.75),
    (224.51, -898.15, 290.08, 171.41), (189.33, -898.56, 284.31, 40.48), (148.81, -898.59, 240.92, -28.90),
]
PIT_NECROMANCERS = [
    (170.21, -898.05, 290.39, -33.82), (256.51, -891.90, 289.23, 44.73), (280.69, -898.58, 206.66, 105.61),
    (207.66, -899.54, 236.63, 50.10),
]
PIT_SLAVES_EACH = 3  # the tester's count
PIT_SLAVE_GAP = 3.0  # guess: metres from the gladiator
PIT_SLAVE_SIDES = (0, 90, -90)  # the tester (retail): one in front of the gladiator, one at each side


def _yaw_deg(fx, fz):
    # a unit's forward is (-sin yaw, -cos yaw) (BezgelorWorld.Spell.Summons)
    return round(math.degrees(math.atan2(-fx, -fz)), 2)


def pit_ring_spawns():
    basis = ('Blood Pit ring before Grond: the in-game place of retail (/loc of a community tester): 6 gladiators '
             'each fighting 3 slaves, 4 necromancers. The gladiators and slaves fight a show fight: blows, but '
             'no damage, all at full health (the tester, retail).')
    out, slave, n = [], 0, 0
    for name, places in (('Blood Pit Gladiator', PIT_GLADIATORS), ('Blood Pit Necromancer', PIT_NECROMANCERS)):
        for (x, y, z, yaw) in places:
            n += 1
            pack = 'kv-pit-%d' % n
            base = {'faction1': 691, 'faction2': 691, 'provenance': 'reference', 'pack': pack, 'basis': basis}
            cn, cv = TRASH[name][0]
            glad = name == 'Blood Pit Gladiator'
            # (the gladiators and their slaves fight a show fight: blows, no damage; Zone.Sparring's "spar")
            spar = {'spar': True} if glad else {}
            out.append(dict(base, id='%s-1' % pack, creature_id={N: cn, V: cv}, name=name,
                            position=[x, y, z], yaw=yaw, **spar))
            if not glad:
                continue
            a = math.radians(yaw)
            for k in range(PIT_SLAVES_EACH):
                t = a + math.radians(PIT_SLAVE_SIDES[k % len(PIT_SLAVE_SIDES)])
                sx, sz = x - math.sin(t) * PIT_SLAVE_GAP, z - math.cos(t) * PIT_SLAVE_GAP
                sn, sv = PIT_SLAVES[slave % len(PIT_SLAVES)]
                slave += 1
                out.append(dict(base, id='%s-%d' % (pack, k + 2), creature_id={N: sn, V: sv}, name='Blood Pit Slave',
                                position=[round(sx, 2), y, round(sz, 2)], yaw=_yaw_deg(x - sx, z - sz), spar=True,
                                provenance='guess', basis=basis + ' The slaves\' places round it: guess.'))
    return out


# Spawns already in the file that move to their sighting.
# Grond waits behind his gate from the start; when objective 445 is done the gate opens and he walks into the arena.
# A community tester's /loc at the gate, facing the middle of the arena (251.34, -899.14, 166.52, yaw 137.59), and
# their word that he stands about 30 m further north-east, behind it: the point 30 m back along that facing.
GROND_START = ([271.56, -899.14, 144.38], 137.59)
# Grond's Gate (Creature2 32778, a door with no model) on the south-east PRP_Door_Osun_A_000 of the Blood Pit
# (map prop 1376282, osundungeon.4040.area), the door next to the tester's point.
GROND_GATE = {
    'creature_id': 32778,
    'name': "e444 - Grond's Gate - Door - Kel Voreth",
    'opens_on_objective': 445,
    'position': [255.63, -925.33, 164.52],
    'yaw': 0,
    'active_prop_id': 1376282,
    'provenance': 'reference',
    'basis': 'Creature2 32778 "e444 - Grond\'s Gate - Door" (a Door with no model, display group 24113: derived) on the '
             'map prop 1376282, PRP_Door_Osun_A_000 of osundungeon.4040.area (position and id, derived), as its '
             'ActivePropId. A community tester\'s report of retail: Grond waits behind it and comes through it into '
             'the arena when the three groups of the Blood Pit are down; the prop is the door 4 m from their /loc at '
             'the gate. The yaw is not drawn (no model).',
}


def grond_gate(doc):
    """Grond behind his gate from the start (still a phase 1 spawn: the map script spawns him at load) and the gate."""
    pos, yaw = GROND_START
    for s in doc['spawns']:
        if s['id'] == 'kv-grond':
            s['position'] = pos
            s['yaw'] = yaw
            s['provenance'] = 'guess'
            s['basis'] = ('Grond the Corpsemaker (boss 1). A community tester\'s report of retail: he waits behind '
                          'Grond\'s Gate (32778) from the start, about 30 m north-east of their /loc at the gate (the place is '
                          'that estimate, so the spawn is a guess; the facing is the /loc\'s), '
                          'facing the middle of the arena; when objective 445 is done '
                          '(three of the Blood Pit\'s gladiators and necromancers down) the gate opens and he walks '
                          'to the middle of the arena, Objective 444 anchor WorldLocation2 25145 (derived). The map '
                          'script spawns this phase 1 spawn at load, passive and invulnerable until he is there.')
    doc['doors'] = [d for d in doc['doors'] if d['creature_id'] != 32778] + [dict(GROND_GATE)]


MOVES = {'kv-blood-pit-announcer': 'Blood Pit Announcer', 'kv-exit': 'Leave the Ruins of Kel Voreth'}


def sightings(extract):
    by_name = {}
    for s in extract['sightings']:
        c = extract['creatures'][s['location_id']]
        x, y, z = int(s['x']), int(s['y']), int(s['z'])
        if (x, y, z) == (0, 0, 0):  # a sighting with no place
            continue
        by_name.setdefault(c['name'], []).append(((x, y - 0.5, z), int(c['id'])))
    return by_name


def flat(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


def places(points):
    """One place per group of sightings within SAME_PLACE, the most-seen point of the group."""
    left = list(points)
    out = []
    while left:
        counts = [sum(1 for q in left if flat(p[0], q[0]) <= SAME_PLACE) for p in left]
        i = max(range(len(left)), key=lambda k: (counts[k], -left[k][0][0], -left[k][0][2]))
        p = left[i]
        out.append((p[0], counts[i], p[1]))
        left = [q for q in left if flat(p[0], q[0]) > SAME_PLACE]
    return sorted(out, key=lambda t: (t[0][2], t[0][0]))


def where(pos, seen, jh_id):
    return ('%s: %d sighting(s) at this place, Datacube https://datacube.nexus/#/creatures/%d'
            % (ARCHIVE, seen, jh_id))


def object_spawns(by_name, factions):
    out = []
    stations = [p for p, _, _ in places(by_name['Kel Voreth Monitoring Station'])]
    for kind, name, creature, objective, what in OBJECTS:
        for i, (pos, seen, jh) in enumerate(places(by_name[name])):
            pos = [float(pos[0]), pos[1], float(pos[2])]
            basis = 'Creature2 %d, objective %d %s (derived); the place is one of %s' % (
                creature[N], objective, what, where(pos, seen, jh))
            if kind == 'monitor':
                below = [s for s in stations if flat(s, pos) <= 15.0 and pos[1] - s[1] > PLATFORM_RISE]
                if below:
                    basis += ('. Retail had it %.1f m above the monitoring station beside it, on top of the jump puzzle '
                              'the station turns on (objective 869); the server builds no platforms, so it stands on the '
                              "station's floor (y %.1f, guess)" % (pos[1] - below[0][1], below[0][1]))
                    pos[1] = below[0][1]
            out.append({'id': 'kv-obj-%s-%d' % (kind, i + 1), 'creature_id': creature, 'name': name, 'position': pos,
                        'yaw': 0.0, 'role': 'object', 'objective': objective, 'provenance': 'reference', 'basis': basis,
                        'faction1': factions.get(creature[N], 219), 'faction2': factions.get(creature[N], 219)})
    kind, name, creature = BLASTER
    for i, (pos, seen, jh) in enumerate(places(by_name[name])):
        out.append({'id': 'kv-blaster-%d' % (i + 1), 'creature_id': creature, 'name': name,
                    'position': [float(pos[0]), pos[1], float(pos[2])], 'yaw': 0.0, 'role': 'hazard', 'keep_height': True,
                    'provenance': 'reference',
                    'basis': ('Creature2 33090 (normal) / 33091 (veteran) "Eldan Phase Blaster - Hazard - Act 2": the exo-lab '
                              'defense over each phase monitor; Phase Blast 36864 (derived). The place is one of %s; it hangs '
                              'about 10 m above its monitor, so it is sent at its own height' % where(pos, seen, jh)),
                    'faction1': 219, 'faction2': 219})
    for sid, name, creature, what in SINGLES:
        [(pos, seen, jh)] = places(by_name[name])
        out.append({'id': sid, 'creature_id': creature, 'name': name, 'position': [float(pos[0]), pos[1], float(pos[2])],
                    'yaw': 0.0, 'role': 'object', 'provenance': 'reference',
                    'basis': 'Creature2 %d "%s" (derived); the place is %s' % (creature, what, where(pos, seen, jh)),
                    'faction1': 219, 'faction2': 219})
    return out


def trash_spawns(by_name):
    out = []
    turn = {}
    for pack, sx, sz, leader, members in PACKS:
        site = (sx, 0, sz)
        used = []

        def take(name):
            near = [t for t in places(by_name[name]) if flat(t[0], site) <= SITE_RADIUS
                    and all(flat(t[0], u) > 2.0 for u in used)]
            near.sort(key=lambda t: -t[1])
            return near[0] if near else None

        def spawn(name, sid, found, fallback):
            ids = TRASH[name][turn.get(name, 0) % len(TRASH[name])]
            turn[name] = turn.get(name, 0) + 1
            if found:
                pos, seen, jh = found
                pos = [float(pos[0]), pos[1], float(pos[2])]
                place = 'the place is the most-seen free one of its kind at the site, %s' % where(pos, seen, jh)
            else:
                pos = fallback
                place = 'too few sightings of its kind at the site: a ring point of 3 m around the leader (guess)'
            used.append(pos)
            return {'id': sid, 'creature_id': {N: ids[0], V: ids[1]}, 'name': name, 'position': pos, 'yaw': 0.0,
                    'pack': pack, 'faction1': 691, 'faction2': 691, 'provenance': 'reference' if found else 'guess',
                    'basis': ('%s pack at (%d, %d): a dense spot of its creatures in %s; %s. Members per pack from %s'
                              % (leader, sx, sz, ARCHIVE, place, GUIDE))}

        first = take(leader)
        if not first:
            sys.exit('no sighting of %s near %s' % (leader, pack))
        lead = spawn(leader, pack + '-1', first, None)
        out.append(lead)
        n = 1
        wanted = sum(c for _, c in members)
        for name, count in members:
            for _ in range(count):
                k = n - 1
                angle = 2 * math.pi * k / max(wanted, 1)
                ring = [round(lead['position'][0] + 3 * math.cos(angle), 2), lead['position'][1],
                        round(lead['position'][2] + 3 * math.sin(angle), 2)]
                n += 1
                out.append(spawn(name, '%s-%d' % (pack, n), take(name), ring))
    return out


def bone_cages(by_name):
    cages = places(by_name['Bone Cage'])
    return {
        'positions': [[float(p[0]), p[1], float(p[2])] for p, _, _ in cages],
        'provenance': 'reference',
        'basis': ('Every place a Bone Cage (Creature2 54294 "[KV] e444 - Grond - Bone Cage", derived) was seen around the '
                  'Blood Pit in %s, Datacube https://datacube.nexus/#/creatures/1042: %d places from %d sightings. The '
                  'arena is ringed by them (reference, https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth)'
                  % (ARCHIVE, len(cages), len(by_name['Bone Cage']))),
    }


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    extract = json.load(open(sys.argv[1]))
    by_name = sightings(extract)
    doc = json.load(open(DOC_PATH))
    factions = {}
    for s in doc['spawns']:
        ids = s['creature_id']
        if isinstance(ids, dict) and ids.get(N) and s.get('faction1'):
            factions[ids[N]] = s['faction1']

    spawns = [s for s in doc['spawns']
              if not s['id'].startswith(('kv-obj-', 'kv-blaster-', 'kv-journal-', 'kv-datacube-',
                                         'kv-pit-', 'kv-ruins-', 'kv-forge-', 'kv-extra-'))]
    for s in spawns:
        if s['id'] in MOVES:
            [(pos, seen, jh)] = places(by_name[MOVES[s['id']]])
            old = s['position']
            s['position'] = [float(pos[0]), pos[1], float(pos[2])]
            s['provenance'] = 'reference'
            s['basis'] = s['basis'].split(' Place: ')[0] + ' Place: %s (was %s).' % (where(pos, seen, jh), old)
    doc['spawns'] = spawns + object_spawns(by_name, factions) + pit_ring_spawns() + trash_spawns(by_name)

    grond_gate(doc)
    for e in doc['encounters']:
        if e['id'] == 'grond':
            e['bone_cages'] = bone_cages(by_name)
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    print('patched ruins-of-kel-voreth.json: %d spawns, %d bone cages'
          % (len(doc['spawns']), len(doc['encounters'][0].get('bone_cages', {}).get('positions', []))))


if __name__ == '__main__':
    main()
