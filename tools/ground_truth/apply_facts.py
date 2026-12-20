#!/usr/bin/env python3
"""Refresh the creature health figures of the instance files from the creature formula and the facts.

    python3 -I tools/ground_truth/apply_facts.py --dry-run   # list what would change
    python3 -I tools/ground_truth/apply_facts.py             # rewrite the instance files

The field is `est_max_health` of a creature in a raid or world-boss file (written by tools/research/gen_common.py).
It is the server's creature formula, `BezgelorWorld.CreatureProperties.max_health/2`: BaseHealth' + 14 x Stamina',
where X' is the creature's Creature2OverrideProperties value or CreatureLevel x archetype x difficulty x tier
(docs/design/semantic-registry.md, "Creature max health"). The formula is what the server gives the creature;
it reproduces the retail spawn captures (final live era) and the archived Jabbithole health of 45 of 53 raid
creatures exactly.

Each record ends up as one of:

  * the archive agrees with the formula (within 1.5%): `provenance` reference, the archive's figure, the
    citation in `basis`; `computed_max_health` is the formula's value;
  * the archive disagrees: the formula's value (the final build's tables), `provenance` derived, and the
    archive's figure kept as `older_era_health` with its citation. The archive pages are Drop 5 or older,
    before WildStar: Reloaded; a page also pools every Creature2 row of a name, so its figure can belong to
    another row. Bezgelor follows the final build;
  * no archive figure: the formula's value, `provenance` derived.

A page is used only when it matches by name in the same instance and gives one level and one health equal
to the record's level. Idempotent. Run it after `tools/research/overlay.py` regenerates a raid.
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gt_common as g  # noqa: E402
import scope  # noqa: E402

TOL = 0.015
FORMULA = 'the creature formula (BaseHealth\' + 14 x Stamina\', final build tables; docs/design/semantic-registry.md)'


def facts():
    p = os.path.join(g.FACTS, 'jabbithole_creatures.json')
    return json.load(open(p, encoding='utf8'))['creatures'] if os.path.exists(p) else {}


def archive_figure(entry, rec):
    """(health, citation) of a page that can speak for this record, or None."""
    if not rec or rec['match']['how'] not in ('name+instance', 'name+instance (pages agree)'):
        return None
    lv, hp = rec.get('level'), rec.get('health')
    if not lv or not hp:
        return None
    l, h = lv['value'], hp['value']
    mine = entry.get('level')
    if l[0] != l[1] or h[0] != h[1]:
        return None
    if not (isinstance(mine, list) and len(mine) == 2 and mine[0] == mine[1] == l[0]):
        return None
    cite = ('Jabbithole (archived) health %s at level %s: %s (snapshot %s, %s)'
            % ('{:,}'.format(h[0]), l[0], hp['source'], hp['snapshot'], hp['game_version']))
    return h[0], cite


def level_of(entry):
    lv = entry.get('level')
    if isinstance(lv, list) and lv:
        return lv[-1]
    return lv if isinstance(lv, int) else 50


def refresh(entry, rec, ours):
    """The record's new health fields (a dict to merge), or None when the formula has no value."""
    formula = ours.max_health(entry['creature_id'], level_of(entry))
    if not formula:
        return None
    fig = archive_figure(entry, rec)
    out = {'computed_max_health': formula}
    drop = []
    if fig and abs(fig[0] - formula) / formula <= TOL:
        basis = '%s; %s gives %s (agrees)' % (fig[1], FORMULA, '{:,}'.format(formula))
        out.update(est_max_health=fig[0], est_max_health_label='reference: ' + basis, provenance='reference', basis=basis)
        drop.append('older_era_health')
    elif fig:
        basis = ('%s gives %s, the final build\'s value; %s differs: an older era (before Reloaded) or another Creature2 row '
                 'of the same name' % (FORMULA, '{:,}'.format(formula), fig[1]))
        out.update(est_max_health=formula, est_max_health_label='derived: ' + basis, provenance='derived', basis=basis,
                   older_era_health=fig[0])
    else:
        out = {'est_max_health': formula, 'est_max_health_label': 'derived: %s at level %s' % (FORMULA, level_of(entry))}
        drop += ['computed_max_health', 'older_era_health']
    return out, drop


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dry-run', action='store_true')
    a = ap.parse_args()
    fx = facts()
    ours = scope.Ours()
    d = os.path.join(g.DATA, 'instances')
    total = changed_files = 0
    for f in g.instance_files():
        path = os.path.join(d, f)
        data = json.loads(open(path, encoding='utf8').read())
        n = [0]

        def walk(o):
            if isinstance(o, dict):
                if isinstance(o.get('creature_id'), int) and isinstance(o.get('est_max_health'), int):
                    res = refresh(o, fx.get(str(o['creature_id'])), ours)
                    if res:
                        new, drop = res
                        before = dict(o)
                        o.update(new)
                        for k in drop:
                            o.pop(k, None)
                        if o != before:
                            n[0] += 1
                            if a.dry_run:
                                print('  %s: %s (%s) %s -> %s (%s)' % (f, o.get('name'), o['creature_id'],
                                                                      '{:,}'.format(before['est_max_health']),
                                                                      '{:,}'.format(o['est_max_health']), o['provenance']))
                for v in list(o.values()):
                    walk(v)
            elif isinstance(o, list):
                for v in o:
                    walk(v)

        walk(data)
        if n[0]:
            total += n[0]
            changed_files += 1
            if not a.dry_run:
                with open(path, 'w', encoding='utf8') as fh:
                    fh.write(json.dumps(data, indent=1, ensure_ascii=False) + '\n')
    print('%s %d creature health records in %d files' % ('would update' if a.dry_run else 'updated', total, changed_files))
    return 0


if __name__ == '__main__':
    sys.exit(main())
