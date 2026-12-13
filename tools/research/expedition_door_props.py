#!/usr/bin/env python3
"""The door props of the expeditions' maps, and the door units bound to them (issue 1575).

    python3 -I tools/research/expedition_door_props.py --index <Patch/ClientData.index> [--check]

The client draws a door prop of its own map (a PROp record of the area files, or a prop of a layout the map places)
shut until a door unit bound to it (ServerEntityCreate's ActivePropId) says open; an unbound door unit standing on
it is drawn inside the shut prop (Outpost M-13's bridge door, Fragment Zero's iris doors, Stormtalon's Lair's Stone
Walls). A map prop's ActivePropId is its id; a layout prop's is (prop << 32) | placement, the placement being the
map's PROp record that places the layout (tools/research/npe/prop_bindings.py, which this reads them with).

Without --check this lists, for each world, every door prop of the map and of its layouts and the instance spawn
bound to it, if any. --check exits 1 when a bound spawn of the instance documents does not stand within 0.05 m of
its prop, or when a binding below names a prop the map does not have.

The bindings (the generator reads them: expedition_phases.py):

* Evil from the Ether (world 3404): the capture's ten door units stand within 1 mm of a door prop each, nine of the
  map and one of the Shade's layout (STR_ShipHand_003 .6.dgn, placed as 7024516). Map/ShiphandHungerFromtheVoid has
  three more door props that no unit stands on: the Skyrunner's airlock (7024525), the shuttle's (7024528), and the
  one between the Crew Quarters and the upper deck (7024520); they stay shut (the group is moved past them).
"""
import argparse
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))

NEAR = 0.05

# Evil from the Ether: instance spawn id -> ActivePropId.
EFTE_BINDINGS = {
    'p4-2': 7059789,
    'p6-1': 7059788,
    'p8-1': 7059787,
    'p8-2': (11757 << 32) | 7024516,
    'p8-3': 7024518,
    'p10-1': 7024519,
    'p11-1': 7059786,
    'p15-2': 7024521,
    'p17-2': 7024522,
    'p17-3': 7024523,
}

EFTE_BASIS_MAP = (" Bound by ActivePropId to the map prop %d, PRP_Shiphand_Door_000 (a PROp record of "
                  "Map/ShiphandHungerFromtheVoid's area files, within 1 mm of the capture's position, same yaw: derived): "
                  "the client draws that prop shut over an unbound door unit (issue 1575); a map prop's ActivePropId is its id.")
EFTE_BASIS_LAYOUT = (" Bound by ActivePropId to prop 11757, PRP_Shiphand_Door_000, of the Shade's layout STR_ShipHand_003 "
                     "(.6.dgn, placed by the map as prop 7024516, dressing 6; within 1 mm of the capture's position: derived): "
                     "the client draws that prop shut over an unbound door unit (issue 1575); a layout prop's ActivePropId is "
                     "(prop << 32) | placement.")


def efte_basis(spawn_id):
    prop = EFTE_BINDINGS[spawn_id]
    return EFTE_BASIS_LAYOUT if prop >= 2 ** 32 else EFTE_BASIS_MAP % prop


WORLDS = {
    3404: ('Map/ShiphandHungerFromtheVoid', 'evil-from-the-ether'),
}


def _rot(q, v):
    x, y, z, w = q
    vx, vy, vz = v
    tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
    return (vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx))


def _door(model):
    """A door's model (PRP_Shiphand_Door_000, PRP_Door_*), not a door's light or frame."""
    m = model.lower()
    return 'door' in m and 'doorlight' not in m


def door_props(index_path, map_path):
    """{ActivePropId: (position, model)} of every door prop of the map's area files and of the layouts they place."""
    sys.path.insert(0, os.path.join(ROOT, 'tools', 'archive'))
    sys.path.insert(0, os.path.join(HERE, 'npe'))
    import unpack  # noqa: E402
    import prop_bindings as pb  # noqa: E402

    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    stem = map_path.split('/')[-1].lower()
    names = {e.path.lower() for e in index.entries
             if e.path.lower().startswith('%s/%s.' % (map_path.lower(), stem)) and e.path.lower().endswith('.area')}
    area = pb.area_records(index, archive, names)
    paths = [e.path for e in index.entries if e.path.lower().endswith('.dgn')]
    out = {}
    for pid, (pos, model, dressing, _yaw, q) in area.items():
        if _door(model):
            out[pid] = (list(pos), model)
        if not model.lower().endswith('.dgn') or dressing == 0xFFFFFFFF:
            continue
        layout = [p for p in paths if p.split('/')[-1].lower() == '%s.%d.dgn' % (model[:-4].lower(), dressing)]
        for lp in layout:
            for uid, (lpos, m, _ly) in pb.read_layout(index_path, lp).items():
                if _door(m):
                    out[(uid << 32) | pid] = ([pos[i] + r for i, r in enumerate(_rot(q, lpos))], m)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--index', required=True, help='Patch/ClientData.index of your client')
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    import json
    bad = []
    named = {3404: set(EFTE_BINDINGS.values())}
    for world, (map_path, slug) in sorted(WORLDS.items()):
        props = door_props(args.index, map_path)
        doc = json.load(open(os.path.join(ROOT, 'apps/bezgelor_data/priv/data/instances/%s.json' % slug)))
        bound = {s['active_prop_id']: s for s in doc['spawns'] if s.get('active_prop_id')}
        for pid in sorted(named[world] - set(props)):
            bad.append('%s: no door prop %d in %s' % (slug, pid, map_path))
        for pid, s in sorted(bound.items()):
            if pid not in props:
                bad.append('%s: %s is bound to %d, not a door prop of the map' % (slug, s['id'], pid))
            elif math.dist(props[pid][0], s['position']) > NEAR:
                bad.append('%s: %s stands %.3f m from its prop %d' % (slug, s['id'], math.dist(props[pid][0], s['position']), pid))
        if not args.check:
            print('== %s (world %d): %d door props' % (slug, world, len(props)))
            for pid, (pos, model) in sorted(props.items(), key=lambda kv: kv[1][0]):
                s = bound.get(pid)
                print('  %-16d %-28s %s  %s' % (pid, model, [round(v, 2) for v in pos], ('%s %s' % (s['id'], s['creature_id'])) if s else 'unbound'))
    for b in bad:
        print(b, file=sys.stderr)
    if bad:
        sys.exit(1)


if __name__ == '__main__':
    main()
