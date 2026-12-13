#!/usr/bin/env python3
"""Put an expedition's NexusForever world-database spawns, with their public
event phases, into its instance document (bezgelor.instance.v2).

NexusForever's world database (`Instance/Expedition/<name>.sql`, in
$XDG_DATA_HOME/bezgelor/re/nf-worlddb) lists each expedition entity with an
`entity_event (id, eventId, phase)` row: the public event phase in which the
entity appears (NF `PublicEventEntityFactory.SpawnEntities(phase)`). The
instance document keeps them as `spawns` with a `phase`; the expedition's
event script spawns phase N's creatures when the event reaches phase N
(docs/research/2026-10-11-matching.md).

    python3 tools/research/expedition_phases.py "<sql>" <instance.json>

Entities that the server cannot show are left out and listed in `notes`
(entity type 11, Platform).
"""
import collections
import json
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)
import math
import re
import sys

SKIP_TYPES = {11}

# The door units bound to the door props they stand on (ActivePropId), by spawn id (issue 1575).
from expedition_door_props import EFTE_BINDINGS, efte_basis  # noqa: E402
BINDINGS = {3404: (EFTE_BINDINGS, efte_basis)}


def parse(sql_path):
    sql = open(sql_path).read()
    blocks = re.split(r'\n-- -{10,}\n-- (.+?)\n-- -{10,}\n', sql)
    ents = []
    for i in range(1, len(blocks), 2):
        name, body = blocks[i], blocks[i + 1]
        m = re.search(r'INSERT INTO `entity` \(([^)]*)\) VALUES(.*?);', body, re.S)
        if not m:
            continue
        cols = [c.strip(' `') for c in m.group(1).split(',')]
        rows = re.findall(r'\(@GUID \+ (\d+),([^)]*)\)', m.group(2))
        phases = {}
        me = re.search(r'INSERT INTO `entity_event` \([^)]*\) VALUES(.*?);', body, re.S)
        if me:
            for idx, _ev, ph in re.findall(r'\(@GUID \+ (\d+), (@EVENTID|\d+), (\d+)\)', me.group(1)):
                phases[idx] = int(ph)
        scripts = {}
        ms = re.search(r'INSERT INTO `entity_script` \([^)]*\) VALUES(.*?);', body, re.S)
        if ms:
            for idx, s in re.findall(r"\(@GUID \+ (\d+), '([^']*)'\)", ms.group(1)):
                scripts[idx] = s
        for idx, rest in rows:
            vals = dict(zip(cols, [x.strip() for x in (str(idx) + ',' + rest).split(',')]))
            ents.append({
                'name': name, 'idx': idx, 'type': int(vals['Type']), 'creature': int(vals['Creature']),
                'x': float(vals['X']), 'y': float(vals['Y']), 'z': float(vals['Z']), 'rx': float(vals['RX']),
                'display': int(vals['DisplayInfo']), 'outfit': int(vals['OutfitInfo']),
                'f1': int(vals['Faction1']), 'f2': int(vals['Faction2']),
                'phase': phases.get(idx), 'script': scripts.get(idx),
            })
    return ents


def main(sql_path, doc_path):
    ents = parse(sql_path)
    doc = json.load(open(doc_path))
    sql_name = sql_path.split('/')[-1]
    spawns = []
    skipped = collections.Counter()
    counter = collections.Counter()
    for e in ents:
        if e['type'] in SKIP_TYPES:
            skipped[(e['type'], e['creature'])] += 1
            continue
        phase = e['phase'] if e['phase'] is not None else 0
        counter[phase] += 1
        spawn = {
            'id': 'p%d-%d' % (phase, counter[phase]),
            'creature_id': e['creature'],
            'name': e['name'],
            'position': [round(e['x'], 3), round(e['y'], 3), round(e['z'], 3)],
            'yaw': round(math.degrees(e['rx']), 2),
            'phase': phase,
            'entity_type': e['type'],
            'display_info': e['display'],
            'outfit_info': e['outfit'],
            'faction1': e['f1'],
            'faction2': e['f2'],
            'source': 'derived',
            'basis': 'NF world DB %s: "%s" (entity_event phase %d)' % (sql_name, e['name'], phase),
        }
        if e['script']:
            spawn['npc_script'] = e['script']
        bindings, basis = BINDINGS.get(doc.get('world_id'), ({}, None))
        if spawn['id'] in bindings:
            spawn['active_prop_id'] = bindings[spawn['id']]
            spawn['basis'] += basis(spawn['id'])
        spawns.append(spawn)
    doc['spawns'] = spawns
    doc['spawn_source'] = 'instance'
    doc['phases'] = {
        'event_id': (doc.get('public_event_ids') or [None])[0],
        'basis': 'NexusForever world DB entity_event.phase: PublicEventEntityFactory.SpawnEntities(phase) spawns that phase\'s entities. '
                 'Phase 0 stands from the start; the event definition (public_event_definitions.json, phase_on) says when each begins.',
        'counts': {str(k): v for k, v in sorted(counter.items())},
    }
    if skipped:
        doc['notes'] = doc.get('notes', []) + [
            'left out (entity types the server cannot show): ' + ', '.join('%s x%d (type %d)' % (c, n, t) for (t, c), n in sorted(skipped.items()))
        ]
    json.dump(canonicalise(doc), open(doc_path, 'w'), indent=1)
    print('wrote %d spawns in %d phases, skipped %s' % (len(spawns), len(counter), dict(skipped)))


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
