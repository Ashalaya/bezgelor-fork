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
  * Grond's Bone Cages (encounter `grond`, `bone_cages`) are every place a Bone Cage was seen.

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
# Spawns already in the file that move to their sighting.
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
              if not s['id'].startswith(('kv-obj-', 'kv-blaster-', 'kv-journal-', 'kv-datacube-'))]
    for s in spawns:
        if s['id'] in MOVES:
            [(pos, seen, jh)] = places(by_name[MOVES[s['id']]])
            old = s['position']
            s['position'] = [float(pos[0]), pos[1], float(pos[2])]
            s['provenance'] = 'reference'
            s['basis'] = s['basis'].split(' Place: ')[0] + ' Place: %s (was %s).' % (where(pos, seen, jh), old)
    doc['spawns'] = spawns + object_spawns(by_name, factions)

    for e in doc['encounters']:
        if e['id'] == 'grond':
            e['bone_cages'] = bone_cages(by_name)
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    print('patched ruins-of-kel-voreth.json: %d spawns, %d bone cages'
          % (len(doc['spawns']), len(doc['encounters'][0].get('bone_cages', {}).get('positions', []))))


if __name__ == '__main__':
    main()
