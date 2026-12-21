#!/usr/bin/env python3
"""Top a live-event spawn file's activation objectives up to their count.

`designed_live_event_spawns.json` (`BezgelorWorld.LiveEvents`) places the units a holiday's
quests use in the open world: a giver at its quest's receiver location, an objective's targets
on its map markers. `tools/designed_spawns/generate.py` does the same for `designed_spawns.json`,
and there it also tops an activation objective up to its `count` on the objective's own markers
(docs/design/designed-values.md, "An activation objective is topped up to its `count` on its own
markers"): a used unit counts once until it respawns, so `count` distinct live units have to
stand for the step to be doable. The live-event file was placed without that step, which left
Dicey Deliveries (9758 Exile, 9759 Dominion) with four package recipients for a step that counts
eight deliveries: a player could reach 4 of 8.

This tool applies the same rule to a live-event spawn file, in general terms: for every
activation objective (QuestObjectiveType 5, 9, 10, 12 or 14) of every quest, when the event's
file already places at least one unit of the objective's targets, the file is topped up on that
objective's markers until `count` units stand (at most MAX_SPAWNS_PER_OBJECTIVE, the generator's
cap). The slots, the 3-to-12 m ring of a marker that needs several units and the marker taken by
each slot are `tools/designed_spawns/generate.py`'s (`marker_slot`), so a top-up here lands where
that tool would put it; the rows the file already holds are the first slots, so the tool adds only
what is missing and never moves a unit.

Every added entry copies `entity_type`, `area_id` and `level` from the first unit of its creature
already standing for the same objective, and carries a `basis` naming the objective, the marker
and the count, and `provenance` "derived" (the client's own marker and the generator's rule).

The units it tops an objective up with are the ones the file already places for that objective
(the members of its reward-pane TargetGroup that stand there, and its `data` when that names a
creature and not a group): a file that places none of an objective's units is left alone, so the
tool never invents a creature the event does not already have.

Usage (from the repository root; needs the client tables):

    python3 tools/designed_spawns/live_event_top_ups.py [--file <spawn file>] [--quest <id> ...] [--check]

`--quest` tops up only the quests named (repeatable; default: every quest the file serves), which
is how a change to a few quests is kept to those. An event's document may carry
`top_up_quests`: the quests whose steps its file has been topped up for. That is the default when
`--quest` is not given, so several changes can top up their own quests of one event in turn: each
adds its ids to the list and its rows to the file, and `--check` holds the whole of it. Without the
list, every quest the file serves is topped up. `--check` writes nothing and exits 1 when the file
differs from what the tool would write.
"""
import argparse
import json
import math
import os
import sys

DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/')
TABLES = os.path.join(DATA_HOME, 'data')
sys.path.insert(0, os.path.join(ROOT, 'tools', 'terrain'))

# The generator's ring and cap (tools/designed_spawns/generate.py), the same values.
RING_MIN, RING_MAX = 3.0, 12.0
MAX_SPAWNS_PER_OBJECTIVE = 12
ON_GROUND = 1.0
# QuestObjectiveTypes whose units are used: ActivateEntity (5), ActivateEntity2 (9), Unknown10 (10),
# SucceedCSI (12) and ActivateTargetGroupChecklist (14).
ACTIVATION_TYPES = (5, 9, 10, 12, 14)


def load(name):
    """A client table: the extracted tables first, as the server reads them, else priv/data."""
    extracted = os.path.join(os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(DATA_HOME, 'data'), name)
    path = extracted if os.path.exists(extracted) else DATA + name
    if not os.path.exists(path):
        sys.exit('client table %s not found: run the extractors (tools/extract/README.md)' % name)
    d = json.load(open(path))
    ks = [k for k in d if k != '_comment']
    return d[ks[0]] if len(ks) == 1 else d


def terrain_reader(world_rows, directory):
    """`(world, x, z) -> height or None`, from the world's map name and its `.bzt` file."""
    cache = {}

    def height(world, x, z):
        if world not in cache:
            from check_spawns import Terrain as Height

            name = ((world_rows.get(world) or {}).get('assetPath') or '').replace('\\', '/').split('/')[-1]
            path = os.path.join(directory, name + '.bzt') if name else None
            cache[world] = Height(path).height if path and os.path.exists(path) else None

        fn = cache[world]
        return fn(x, z) if fn else None

    return height


def ring(center, radius, slot, share):
    """The generator's `ring`: the `slot`th of `share` units on a marker."""
    if share <= 1:
        return list(center)
    r = max(RING_MIN, min(RING_MAX, radius * 0.5))
    a = 2 * math.pi * slot / share
    return [center[0] + r * math.cos(a), center[1], center[2] + r * math.sin(a)]


def marker_slot(markers, slot, count):
    """The generator's `marker_slot` without its retries: the place of the unit at `slot` of
    `count` across `markers`."""
    m = markers[slot % len(markers)]
    center = (m['position0'], m['position1'], m['position2'])
    share = sum(1 for k in range(count) if k % len(markers) == slot % len(markers))
    return ring(center, m['radius'], slot // len(markers), share), m


def grounded(height, world, m, pos, sibling):
    """Where a top-up unit stands, in the world of `m`, given the first unit the file placed there
    (`sibling`).

    The generator's `grounded` puts a ring place off a marker that stands on the terrain on the
    terrain. That rule cannot decide a marker the client draws off the terrain (a city plaza
    whose marker hangs 14.6 m under it, a deck 12 m over it): it keeps the marker's height there,
    which buries or floats the unit, and the client offers no unit beyond 5 m of the floor the
    player stands on (`BezgelorWorld.Zone.ReachLog`). A marker like that is a marker the file
    already placed a unit on, and where that unit stands is the floor this one stands on: the
    top-up copies its height, as it copies `entity_type`, `area_id` and `level`. So siblings of
    one marker stand on one floor, whatever the marker's own height is.

    The unit's height is its sibling's, whatever its horizontal place: that is the floor its
    creature stands on. The generator's rule has no part in it; it answers what the marker's height
    cannot, and a unit of one creature placed on the ring of its marker's plaza stands on the plaza.
    """
    if sibling is not None and len(sibling.get('position') or []) == 3:
        return [pos[0], sibling['position'][1], pos[2]]
    return generator_grounded(height, world, m, pos)


def generator_grounded(height, world, m, pos):
    """The generator's `grounded`: a ring place off a marker that stands on the terrain keeps the
    marker's height, so the unit stands on the ground there instead."""
    center = (m['position0'], m['position1'], m['position2'])
    off = math.hypot(pos[0] - center[0], pos[2] - center[2])
    if off < 0.01:
        return pos

    at_marker = height(world, center[0], center[2])
    here = height(world, pos[0], pos[2])

    if at_marker is None or here is None:
        return pos
    if abs(center[1] - at_marker) > ON_GROUND or abs(here - center[1]) > off:
        return pos

    return [pos[0], here, pos[2]]


def group_members(groups, gid, seen=()):
    g = groups.get(gid)
    if not g or gid in seen:
        return []
    out = []
    for i in range(7):
        m = g.get('data%d' % i, 0)
        if m:
            out.append(m)
    return out


def objective_targets(o, creatures, groups):
    """The creatures an objective's units are: the members of its reward-pane TargetGroup (or of
    `data` when that names a group), and `data` itself when it names a creature and not a group."""
    ids = [m for m in group_members(groups, o.get('targetGroupIdRewardPane') or 0) if m in creatures]
    data = o.get('data') or 0
    if data in creatures and data not in groups:
        ids.append(data)
    elif data and data not in creatures:
        ids += [m for m in group_members(groups, data) if m in creatures]
    return list(dict.fromkeys(ids))


def markers_of(o, world_locations):
    out = []
    for i in range(4):
        w = world_locations.get(o.get('worldLocationsIdIndicator%02d' % i) or 0)
        if w:
            out.append(w)
    return out


def top_up(events, quests, objectives, groups, creatures, world_locations, height, only=None):
    """`events` with every activation objective of a quest the file serves topped up (`only`: the
    quest ids to do, all of them when nil, else the event document's `top_up_quests` when it has
    one, else every quest the file serves)."""
    added = []

    for event_id, doc in events.items():
        if only is None and doc.get('top_up_quests') is not None:
            mine = set(doc['top_up_quests'])
        else:
            mine = only
        spawns = doc.get('spawns') or []
        standing = {i for i, s in enumerate(spawns)}
        placed = [(i, s) for i, s in enumerate(spawns)]
        file_creatures = {s['creature_id'] for s in spawns}

        for qid in sorted(quests):
            if mine is not None and qid not in mine:
                continue
            q = quests[qid]
            keys = ['objective0'] + ['objective%02d' % i for i in range(1, 6)]

            for key in keys:
                o = objectives.get(q.get(key) or 0)
                if not o or o.get('type') not in ACTIVATION_TYPES:
                    continue
                ids = objective_targets(o, creatures, groups)
                if not ids or not (set(ids) & file_creatures):
                    continue
                count = max(min(o.get('count', 1), MAX_SPAWNS_PER_OBJECTIVE), 1)
                if count <= 1:
                    continue
                markers = markers_of(o, world_locations)
                if not markers:
                    continue
                world = markers[0]['worldId']
                standing = {s['creature_id'] for s in spawns if s['world_id'] == world}
                # The units the file already places for the objective are the ones it is topped
                # up with: a creature the objective names but the event does not put in this world
                # is not the file's to add.
                ids = [cid for cid in ids if cid in standing]
                if not ids:
                    continue
                mine = [(i, s) for i, s in placed if s['creature_id'] in ids and s['world_id'] == world]
                if len(mine) >= count:
                    continue
                # The rows the file already holds are the first slots, in the file's order.
                for slot in range(len(mine), count):
                    cid = ids[slot % len(ids)]
                    pos, m = marker_slot(markers, slot, count)
                    first = next((s for _, s in mine if s['creature_id'] == cid), None)
                    template = first or (mine[0][1] if mine else None)
                    if template is None:
                        continue
                    sibling = next((s for _, s in mine if s['creature_id'] == cid), None) or \
                        next((s for _, s in mine if s['world_id'] == m['worldId']), None)
                    pos = grounded(height, m['worldId'], m, pos, sibling)
                    added.append((event_id, {
                        'world_id': m['worldId'],
                        'creature_id': cid,
                        'entity_type': template['entity_type'],
                        'position': [round(v, 3) for v in pos],
                        'rotation': [0.0, 0.0, 0.0],
                        'area_id': m.get('worldZoneId', 0) or template.get('area_id', 0),
                        'level': template.get('level', 1),
                        'provenance': 'derived',
                        'basis': ('objective %d counts %d and its units stand on its markers, a used one '
                                  'counting once until it respawns: top-up slot %d of %d on marker '
                                  'WorldLocation2 %d. derived from this client row by the rule '
                                  'designed_spawns.json uses (an activation step needs its count in '
                                  'distinct live units, topped up on its own markers); no recording of '
                                  'retail placement'
                                  % (o['ID'], count, slot + 1, count, m['ID'])),
                    }))

    # Appended after the event's own units, so nothing already placed moves.
    for event_id, row in added:
        events[event_id]['spawns'].append(row)

    return events, len(added)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--file', default=DATA + 'designed_live_event_spawns.json')
    ap.add_argument('--terrain', default=os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(DATA_HOME, 'terrain'),
                    help='the terrain files (tools/terrain/extract_terrain.py); without them a top-up keeps its marker height')
    ap.add_argument('--quest', type=int, action='append',
                    help='top up only this quest (repeatable; default: every quest the file serves)')
    ap.add_argument('--check', action='store_true',
                    help='exit 1 when the file differs from what the tool would write')
    args = ap.parse_args()

    doc = json.load(open(args.file))
    creatures = {c['ID'] for c in load('creatures_part1.json')}
    for i in range(2, 5):
        creatures |= {c['ID'] for c in load('creatures_part%d.json' % i)}
    quests = {q['ID']: q for q in load('quests.json')}
    objectives = {o['ID']: o for o in load('quest_objectives.json')}
    groups = {g['ID']: g for g in load('TargetGroup.json')}
    world_locations = {w['ID']: w for w in load('world_locations.json')}

    only = set(args.quest) if args.quest else None
    height = terrain_reader({w['ID']: w for w in load('World.json')}, args.terrain)
    events, added = top_up(doc.get('events') or {}, quests, objectives, groups, creatures, world_locations,
                           height, only=only)
    doc['events'] = events
    text = json.dumps(doc, indent=1) + '\n'

    if args.check:
        current = open(args.file).read()
        if current != text:
            sys.exit('%s is not what the tool writes: run tools/designed_spawns/live_event_top_ups.py'
                     % os.path.relpath(args.file, ROOT))
        print('%s is current' % os.path.relpath(args.file, ROOT))
        return

    open(args.file, 'w').write(text)
    print('%d top-up unit(s) added to %s' % (added, os.path.relpath(args.file, ROOT)))


if __name__ == '__main__':
    main()
