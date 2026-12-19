"""What the built instances (instances/*.json) say about each creature: level, estimated health, abilities."""
import json
import os

import gt_common as g


def _cids(v):
    if isinstance(v, int):
        return [v] if v > 0 else []
    if isinstance(v, dict):
        return [x for x in v.values() if isinstance(x, int) and x > 0]
    if isinstance(v, list):
        return [x for x in v if isinstance(x, int) and x > 0]
    return []


def instance_facts():
    """cid -> {'instances': {slug: {'level': [lo, hi] | None, 'est_max_health': int | None, 'roles': set,
                                    'instance_level': dict}},
               'abilities': {name: spell4_id}, 'names': set}"""
    out = {}
    d = os.path.join(g.DATA, 'instances')

    def rec(cid):
        return out.setdefault(cid, {'instances': {}, 'abilities': {}, 'names': set()})

    for f in g.instance_files():
        data = json.load(open(os.path.join(d, f)))
        slug = data.get('slug') or f[:-5]
        lv = data.get('level') if isinstance(data.get('level'), dict) else {}

        def entry(cid):
            return rec(cid)['instances'].setdefault(slug, {'level': None, 'est_max_health': None, 'roles': set(),
                                                           'instance_level': lv})

        def walk(o, role=None):
            if isinstance(o, dict):
                r = o.get('role') or role
                ids = _cids(o.get('creature_id')) + _cids(o.get('boss_creature_id')) + _cids(o.get('creature_ids'))
                # a raid encounter lists its abilities beside `creatures` (the boss rows), not beside a creature_id
                if o.get('abilities') and isinstance(o.get('creatures'), list):
                    for c in o['creatures']:
                        if isinstance(c, dict):
                            ids += _cids(c.get('creature_id'))
                for cid in ids:
                    e = entry(cid)
                    if r:
                        e['roles'].add(r)
                    if isinstance(o.get('level'), list) and len(o['level']) == 2:
                        e['level'] = o['level']
                    if isinstance(o.get('est_max_health'), int):
                        e['est_max_health'] = o['est_max_health']
                    if o.get('name'):
                        rec(cid)['names'].add(o['name'])
                    # an encounter object lists the boss's abilities
                    for ab in o.get('abilities') or []:
                        if isinstance(ab, dict) and ab.get('name'):
                            rec(cid)['abilities'][ab['name']] = ab.get('spell4_id')
                for v in o.values():
                    walk(v, r)
            elif isinstance(o, list):
                for v in o:
                    walk(v, role)

        walk(data)
    return out


def encounters_by_creature():
    """cid -> [(instance slug, encounter dict)] for every encounter object that names the creature."""
    out = {}
    d = os.path.join(g.DATA, 'instances')
    for f in g.instance_files():
        data = json.load(open(os.path.join(d, f)))
        slug = data.get('slug') or f[:-5]
        for e in data.get('encounters') or []:
            if not isinstance(e, dict):
                continue
            ids = set(_cids(e.get('creature_id')))
            for c in e.get('creatures') or []:
                if isinstance(c, dict):
                    ids |= set(_cids(c.get('creature_id')))
            for cid in ids:
                out.setdefault(cid, []).append((slug, e))
    return out


def mode_levels(ifacts, cid):
    """Every level at which the built instances place the creature: its own level list where the instance gives one
    (raids), else the instance's normal / veteran / plain creature levels."""
    out = set()
    for ent in (ifacts.get(cid, {}).get('instances') or {}).values():
        if ent['level']:
            out |= set(ent['level'])
        else:
            il = ent['instance_level']
            for k in ('normal_creature_level', 'veteran_creature_level', 'creature_level'):
                if il.get(k):
                    out.add(il[k])
    return sorted(out)


def boss_ids(ifacts=None):
    """Creature ids of the bosses and minibosses of the built instances: every encounter's creatures, every `minibosses`
    section creature (raids), and every spawn whose role is boss or miniboss."""
    ifacts = ifacts or instance_facts()
    out = set(encounters_by_creature())
    for cid, e in ifacts.items():
        if any({'boss', 'miniboss'} & ent['roles'] for ent in e['instances'].values()):
            out.add(cid)
    d = os.path.join(g.DATA, 'instances')
    for f in g.instance_files():
        data = json.load(open(os.path.join(d, f)))
        for m in data.get('minibosses') or []:
            if isinstance(m, dict):
                for c in m.get('creatures') or []:
                    if isinstance(c, dict):
                        out |= set(_cids(c.get('creature_id')))
                out |= set(_cids(m.get('creature_id')))
    return out
