"""What our data contains that the ground-truth pass cares about.

Scope (this pass): every creature spawned in the levelling zones Bezgelor uses (Northern Wilds, Algoroc,
Celestion, Everstar Grove, Crimson Isle, Levian Bay, Whitevale), every creature of a built instance
(`instances/*.json`, all ids found under any `creature_id` / `creature_ids` key), the vendors among them, and
the quests of those zones.
"""
import collections
import json
import os

import gt_common as g

# Creature max health (BezgelorWorld.CreatureProperties): BaseHealth' + 14 x Stamina'
BASE_HEALTH, STAMINA = 7, 40
HEALTH_PER_STAMINA = 14
OVERRIDDEN = (BASE_HEALTH, STAMINA)

SCOPE_ZONES = ['Northern Wilds', 'Algoroc', 'Celestion', 'Everstar Grove', 'Crimson Isle', 'Levian Bay', 'Whitevale']
# GT_ALL_ZONES=1 widens the creature scope to every zone we spawn creatures in (Eldan UI's adventure guide wants every
# zone's rares, elites and world bosses; the archived pages record the retail rank, so no rank rule is guessed here).
# Quests keep SCOPE_ZONES.
ALL_ZONES = os.environ.get('GT_ALL_ZONES') == '1'


class Ours:
    def __init__(self):
        self.texts = g.jload('texts.json')['texts']
        self.zones = {z['id']: z for z in g.jload('zones.json')['zones']}
        self.creatures = {c['id']: c for c in g.jload('creatures.json')['creatures']}
        self.items = {i['id']: i for i in g.jload('items.json')['items']}
        self.quests = {q['ID']: q for q in g.jload('quests.json')['quest2']}
        self._spawns = None
        self._tables = {}
        self._overrides = None

    def table(self, fname, key):
        if fname not in self._tables:
            self._tables[fname] = {r['ID']: r for r in g.jload(fname)[key]}
        return self._tables[fname]

    def default_property(self, cid, level, prop):
        """A creature property as BezgelorWorld.CreatureProperties computes it: the Creature2OverrideProperties value
        when the creature has one (BaseHealth and Stamina only), else CreatureLevel[level] x Creature2ArcheType x
        Creature2Difficulty x Creature2Tier."""
        c = self.creatures.get(cid)
        row = self.table('CreatureLevel.json', 'creaturelevel').get(level)
        if not c or not row:
            return None
        own = self.overrides().get(cid, {})
        if prop in OVERRIDDEN and prop in own:
            return own[prop]
        v = row['values'][prop]
        for fname, key, idf in (('Creature2ArcheType.json', 'creature2archetype', 'archetype_id'),
                                ('Creature2Difficulty.json', 'creature2difficulty', 'difficulty_id'),
                                ('Creature2Tier.json', 'creature2tier', 'tier_id')):
            m = self.table(fname, key).get(c.get(idf))
            if m:
                v *= m['multipliers'][prop]
        return v

    def max_health(self, cid, level):
        """Max health (UnitProperty2 7, BaseHealth) of a Creature2 row at a level, as BezgelorWorld.CreatureProperties
        computes it: BaseHealth' + 14 x Stamina' (docs/design/semantic-registry.md, "Creature max health")."""
        b = self.default_property(cid, level, BASE_HEALTH)
        if b is None:
            return None
        return int(b + HEALTH_PER_STAMINA * self.default_property(cid, level, STAMINA))

    def table_max_health(self, cid, level):
        """The formula before the 2026-10-12 correction (CreatureLevel x multipliers, no Stamina, no overrides), for
        the before/after comparison."""
        c = self.creatures.get(cid)
        row = self.table('CreatureLevel.json', 'creaturelevel').get(level)
        if not c or not row:
            return None
        v = row['values'][BASE_HEALTH]
        for fname, key, idf in (('Creature2ArcheType.json', 'creature2archetype', 'archetype_id'),
                                ('Creature2Difficulty.json', 'creature2difficulty', 'difficulty_id'),
                                ('Creature2Tier.json', 'creature2tier', 'tier_id')):
            m = self.table(fname, key).get(c.get(idf))
            if m:
                v *= m['multipliers'][BASE_HEALTH]
        return int(v)

    def overrides(self):
        if self._overrides is None:
            self._overrides = {r['ID']: {p: v for p, v in r['properties']}
                               for r in g.jload('Creature2OverrideProperties.json')['creature2overrideproperties']}
        return self._overrides

    def text(self, tid):
        return g.clean_text(self.texts.get(str(tid))) if tid else None

    def creature_name(self, cid):
        c = self.creatures.get(cid)
        return self.text(c['name_text_id']) if c else None

    def item_name(self, iid):
        i = self.items.get(iid)
        return self.text(i['name_text_id']) if i else None

    def top_zone(self, zone_id):
        seen = 0
        while zone_id in self.zones and self.zones[zone_id].get('parent_zone_id') and seen < 8:
            zone_id = self.zones[zone_id]['parent_zone_id']
            seen += 1
        return zone_id

    def top_zone_name(self, zone_id):
        z = self.zones.get(self.top_zone(zone_id))
        return self.text(z['name_text_id']) if z else None

    def spawns(self):
        """creature_id -> {'zones': Counter(top zone name), 'levels': Counter(level), 'healths': Counter, 'count': n}
        from creature_spawns.json (NexusForever's retail-sniff import: stat 0 = health, stat 10 = level)."""
        if self._spawns is not None:
            return self._spawns
        out = collections.defaultdict(lambda: {'zones': collections.Counter(), 'levels': collections.Counter(),
                                               'healths': collections.Counter(), 'count': 0, 'areas': collections.Counter(),
                                               'pairs': collections.Counter()})
        for zs in g.jload('creature_spawns.json')['zone_spawns']:
            for sp in zs['creature_spawns']:
                e = out[sp['creature_id']]
                e['count'] += 1
                e['zones'][self.top_zone_name(sp['area_id']) or zs['zone_name']] += 1
                lvl = hp = None
                for st in sp.get('stat_overrides', []):
                    if st['stat_id'] == 10 and st['value'] > 0:
                        lvl = int(st['value'])
                        e['levels'][lvl] += 1
                    if st['stat_id'] == 0 and st['value'] > 0:
                        hp = int(st['value'])
                        e['healths'][hp] += 1
                if lvl and hp:
                    e['pairs'][(lvl, hp)] += 1
        self._spawns = dict(out)
        return self._spawns


def instance_creatures():
    """creature_id -> list of (instance slug, role) for every creature id found in instances/*.json."""
    out = collections.defaultdict(list)
    d = os.path.join(g.DATA, 'instances')
    for f in sorted(os.listdir(d)):
        data = json.load(open(os.path.join(d, f)))
        slug = data.get('slug') or f[:-5]

        def walk(o, role=None):
            if isinstance(o, dict):
                r = o.get('role') or role
                for k, v in o.items():
                    if k in ('creature_id', 'boss_creature_id') and isinstance(v, int) and v > 0:
                        out[v].append((slug, r))
                    elif k in ('creature_id',) and isinstance(v, dict):
                        for vv in v.values():
                            if isinstance(vv, int) and vv > 0:
                                out[vv].append((slug, r))
                    elif k == 'creature_ids' and isinstance(v, list):
                        for vv in v:
                            if isinstance(vv, int) and vv > 0:
                                out[vv].append((slug, r))
                    else:
                        walk(v, r)
            elif isinstance(o, list):
                for v in o:
                    walk(v, role)

        walk(data)
    return dict(out)


def scope_creatures(ours):
    """creature_id -> why it is in scope: {'zones': [...], 'instances': [...]}."""
    sp = ours.spawns()
    res = {}
    for cid, e in sp.items():
        zs = [z for z in e['zones'] if ALL_ZONES or z in SCOPE_ZONES]
        if zs:
            res[cid] = {'zones': zs, 'instances': []}
    for cid, lst in instance_creatures().items():
        r = res.setdefault(cid, {'zones': [], 'instances': []})
        r['instances'] = sorted({s for s, _ in lst})
    return res


# npc_vendors rows that offer a service (bank, auction house, trainer, hairdresser) and sell no stock list
SERVICE_VENDOR_TYPES = {'banker', 'guild_bank', 'shared_realm_bank', 'auctioneer', 'commodity_broker', 'credd_exchange',
                        'stylist', 'ability_trainer', 'cooking_trainer', 'farming_trainer', 'fishing_trainer',
                        'artisan_trainer'}


def vendor_scope(ours):
    """creature_id -> {'zones': [...], 'instances': []} for every merchant that stands somewhere in the world we spawn
    (the levelling zones, the capitals, Grimvault, ...): the vendors whose stock an archived page can settle.
    Service NPCs (banks, trainers, ...), vendors with no spawn and creatures with no name are left out."""
    sp = ours.spawns()
    res = {}
    for v in g.jload('npc_vendors.json')['npc_vendors']:
        cid = v['creature_id']
        if v['vendor_type'] in SERVICE_VENDOR_TYPES or cid not in sp or not ours.creature_name(cid):
            continue
        res[cid] = {'zones': sorted(sp[cid]['zones']), 'instances': []}
    return res


def scope_quests(ours):
    out = {}
    for qid, q in ours.quests.items():
        zn = ours.top_zone_name(q.get('worldZoneId') or 0)
        if zn in SCOPE_ZONES:
            out[qid] = zn
    return out


def starter_items(ours):
    """item id -> [quest ids]: Item2 rows whose `quest2IdActivation` is a quest that names the item as its `preq_item`
    (the quests that start from an item in the bags rather than from a giver)."""
    act = {r['ID']: r.get('quest2IdActivation', 0) for r in g.jload('Item2QuestActivation.json')['item2questactivation']}
    out = collections.defaultdict(list)
    for qid, q in ours.quests.items():
        item = q.get('preq_item')
        if item and act.get(item) == qid:
            out[item].append(qid)
    return dict(out)
