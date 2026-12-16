#!/usr/bin/env python3
"""Protogames Academy (world 3173, public event 667): damage and healing of the bosses' spells.

Reads the extracted client tables (BEZGELOR_DATA_DIR, else ~/.local/share/bezgelor/data)
and computes, for every spell of the seven bosses, the base value the way Bezgelor
(DamageCalculator.base_value, after the client's EffectValue) computes it for a
creature caster:

    multiplier * (stat part + (base + unit part) * type multiplier)

stat part = sum(parameter value * stat), assault power = AssaultRating * GameFormula 1266 f0,
capped and divided for NPCs by GameFormula 712. Values are BEFORE variance (95-102%),
armor, crit, glancing and any encounter damage_scale.

Usage:  python3 boss_damage.py [--out file.md] [--json file.json]
"""
import json, os, re, struct, sys, math, argparse

DATA = os.environ.get("BEZGELOR_DATA_DIR") or os.path.join(
    os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "bezgelor", "data")

def load(name, key):
    p = os.path.join(DATA, name)
    if not os.path.exists(p):
        sys.exit(f"missing: {p}")
    with open(p, encoding="utf-8") as f:
        d = json.load(f)
    rows = d.get(key)
    if rows is None:
        rows = d[list(d.keys())[0]]
    return rows

def by_id(rows):
    return {(r.get("ID") if "ID" in r else r.get("id")): r for r in rows}

spells = by_id(load("spells.json", "spells"))
effects = {}
for e in load("Spell4Effects.json", "spell4effects"):
    effects.setdefault(e["spellId"], []).append(e)
tel = {}
for t in load("Spell4Telegraph.json", "spell4telegraph"):
    tel.setdefault(t.get("spell4Id"), []).append(t.get("telegraphDamageId"))
td = by_id(load("TelegraphDamage.json", "telegraphdamage"))
pre = by_id(load("prerequisites.json", "prerequisite"))
gf = by_id(load("GameFormula.json", "gameformula"))
up = by_id(load("UnitProperty2.json", "unitproperty2"))
creatures = by_id(load("creatures.json", "creatures"))
clevel = by_id(load("CreatureLevel.json", "creaturelevel"))
arche = by_id(load("Creature2ArcheType.json", "creature2archetype"))
diffc = by_id(load("Creature2Difficulty.json", "creature2difficulty"))
tier = by_id(load("Creature2Tier.json", "creature2tier"))
try:
    overrides = {r["ID"]: dict((p, v) for p, v in r["properties"])
                 for r in load("Creature2OverrideProperties.json", "creature2overrideproperties")}
except SystemExit:
    overrides = {}

def g(m, k):
    return (m or {}).get(k) or 0

def f32(bits):
    v = struct.unpack("<f", struct.pack("<I", int(bits) & 0xFFFFFFFF))[0]
    return 0.0 if (math.isnan(v) or math.isinf(v)) else v

# ---- Creature properties (BezgelorWorld.CreatureProperties) ----
LAST = max(clevel)
def prop(cid, level, p):
    c = creatures.get(cid, {})
    ov = overrides.get(cid, {})
    if p in (7, 40) and p in ov:
        base_val = ov[p]
        if p == 7:
            return base_val + 14 * prop(cid, level, 40)
        return base_val
    u = up.get(p)
    if u is None:
        return 0.0
    default = float(u.get("defaultValue", 0) or 0)
    flags = u.get("flags", 0) or 0
    if flags & 1:
        v = default
    else:
        row = clevel.get(LAST if p >= 100 else level)
        idx = p - 100 if p >= 100 else p
        vals = (row or {}).get("values") or []
        v = float(vals[idx]) if idx < len(vals) else default
    for tbl, key in ((arche, "archetype_id"), (diffc, "difficulty_id"), (tier, "tier_id")):
        r = tbl.get(c.get(key))
        if r:
            m = r.get("multipliers") or []
            v *= float(m[p]) if p < len(m) else 1.0
    if p == 7:
        v += 14 * prop(cid, level, 40)
    return v

# ---- Effect value (BezgelorWorld.Spell.DamageCalculator.base_value) ----
STAT = {1: 0, 2: 1, 3: 2, 4: 3, 5: 4, 11: 40}
STATP = {1, 2, 3, 4, 5, 11, 12, 13}
PNAME = {7: "% target max health", 8: "% caster max health", 19: "% target current health",
         21: "% target missing health", 15: "% target shield", 17: "% target max shield",
         10: "x level", 18: "x level budget"}

def params(e):
    return [(g(e, f"parameterType0{i}"), float(g(e, f"parameterValue0{i}"))) for i in range(4) if g(e, f"parameterType0{i}")]

def formula(i):
    return gf.get(i, {})

def level_budget(level):
    mid, high, low = formula(65), formula(253), formula(991)
    if level < g(mid, "dataint0"):
        f, x = low, level - g(low, "dataint0")
    elif level < g(high, "dataint0"):
        f, x = mid, level - g(mid, "dataint0")
    else:
        f, x = high, level - g(high, "dataint0")
    return g(f, "datafloat0") * math.exp(g(f, "datafloat01") * x) + g(f, "datafloat02") * (x ** g(f, "datafloat03") if x else (1.0 if g(f, "datafloat03") == 0 else 0.0))

def effect_value(cid, level, e):
    f1266 = formula(1266)
    ap_s, sp_s = g(f1266, "datafloat0") or 0.25, g(f1266, "datafloat01") or 0.25
    sp = 0.0
    unit = 0.0
    target_terms = []
    for t, v in params(e):
        if t in STAT:
            sp += prop(cid, level, STAT[t]) * v
        elif t == 12:
            sp += prop(cid, level, 35) * ap_s * v
        elif t == 13:
            sp += prop(cid, level, 36) * sp_s * v
        elif t == 8:
            unit += prop(cid, level, 7) * v
        elif t == 10:
            unit += level * v
        elif t == 18:
            unit += level_budget(level) * v
        elif t in PNAME:
            target_terms.append((t, v))
    sp = math.floor(sp + 0.5) if sp >= 0 else math.ceil(sp - 0.5)
    typ = g(e, "effectType")
    if typ == 5:
        tm, tb = f32(g(e, "dataBits02")), g(e, "dataBits03")
    elif typ in (8, 10, 12, 0x21, 0x76, 0x8A):
        tm, tb = f32(g(e, "dataBits00")), g(e, "dataBits01")
    else:
        tm, tb = 1.0, 0
    typed = (tb + unit) * tm
    # NPC normalisation (GameFormula 712)
    f = formula(712)
    per_level = g(f, "datafloat0") or 70.0
    offset = g(f, "datafloat01") or 100.0
    growth = g(f, "datafloat02") or 1.0
    divisor = g(f, "datafloat03") or 2.0
    sv = [v for t, v in params(e) if t in STATP]
    mean = abs(sum(sv) / len(sv)) if sv else 0.0
    cap = (level * per_level + offset) * mean
    div = (lambda x: 0.0 if divisor == 0 else x / divisor)
    if sp <= cap:
        sp2 = div(sp)
    else:
        ex = 0.0 if cap == 0 else (sp - cap) / cap
        sp2 = ((1.0 - math.exp(-ex)) * growth + 1.0) * div(cap)
    typed = div(typed)
    floor = 0.0 if typ in (8, 5, 0x8A) else 1.0
    idx = g(e, "damageType") + 140
    mult = max(floor, prop(cid, level, idx)) if idx < 197 else floor
    tgt = [(PNAME[t], v * tm * mult / divisor) for t, v in target_terms]
    return mult * (sp2 + typed), sp, cap, tgt

# ---- Bosses ----
TAGS = [
    ("Invulnotron", "e4342", (67475, 10), (71082, 50)),
    ("Gromka the Flamewitch", "e4496", (67594, 10), (71319, 50)),
    ("Iruki Boldbeard", "e4495", (67663, 10), (71538, 50)),
    ("Seek-N-Slaughter", "e4497", (67668, 10), (71203, 50)),
    ("Icebox Mk. 2", "e4498", (67757, 10), (71205, 50)),
    ("Super-Invulnotron", "e4499", (68096, 10), (71209, 50)),
    ("Wrathbone", "e4346", (67944, 10), (71226, 50)),
]
# Spells a helper unit casts (description pattern -> creature normal/veteran, name)
HELPER = [
    (r"Fire Totem", (67609, 71320), "Fire Totem"),
    (r"Flame Wave", (67619, 71321), "Flame Wave spawner"),
    (r"Bomb (Explosion|Fuse)", (67724, 71204), "Bomb-O-Tron"),
    (r"Frost Machine", (67738, 71207), "Frost Machine"),
    (r"Melee Mech", (68242, 71208), "Melee Mech"),
    (r"Botherbot", (68101, 71213), "Botherbot"),
    (r"Pillar|Tower|Generator", (68062, 68062), "Energized Generator"),
    (r"Fire Add|Adds \(Detonate|Fire Elemental", (67977, 71229), "Flameling"),
    (r"Meteor Add", (68025, 68025), "Meteor unit"),
    (r"Sharpnel|Shrapnel", (68095, 68095), "Rock Shrapnel"),
    (r"Burn Down \(Detonate", (68079, 68079), "Summoned Bomb"),
]
DT = {1: "physical", 2: "tech", 3: "magic", 4: "heal"}
CC = 'Stun Sleep Root Disarm Silence Polymorph Fear Hold Knockdown Vulnerability VulnerabilityWithAct Disorient Disable Taunt DeTaunt Blind Knockback Pushback Pull PositionSwitch Tether Snare Interrupt Daze Subdue Grounded DisableCinematic AbilityRestriction'.split()

def diff_of(e):
    for k in ("prerequisiteIdTargetApply", "prerequisiteIdCasterApply"):
        p = pre.get(g(e, k))
        if p and (p.get("prerequisiteTypeId0") == 143 or p.get("prerequisiteTypeId00") == 143):
            return "V" if (p.get("value0") or p.get("value00")) else "N"
    return ""

def shape(tid):
    t = td.get(tid)
    if not t:
        return None
    sh = t.get("damageShapeEnum", 0)
    p = [round(float(t.get(f"param0{k}", 0) or 0), 1) for k in range(4)]
    return {0: f"circle r{p[0]:g}", 1: f"ring {p[0]:g}-{p[1]:g}", 2: f"rectangle {p[0]:g}x{p[2]:g}",
            7: f"rectangle {p[0]:g}x{p[2]:g}", 3: f"cross {p[0]:g}x{p[2]:g}", 4: f"cone {p[1]:g}m {p[2]:g}°",
            8: f"cone {p[1]:g}m {p[2]:g}°", 5: f"pie r{p[1]:g} {p[2]:g}°"}.get(sh, f"shape{sh}")

out, js = [], []
def w(s=""):
    out.append(s)

f1266 = formula(1266)
w("# Protogames Academy: boss spells with numbers")
w()
w(f"Data: `{DATA}`. GameFormula 1266 f0 (assault power scale) = {g(f1266,'datafloat0')}, 712 = "
  f"{[g(formula(712),k) for k in ('datafloat0','datafloat01','datafloat02','datafloat03')]}")
w()
w("Columns: **base** = a hit before variance (95-102%), armor, crit, glancing and any damage_scale; "
  "DoT = per tick, x ticks = total. N = normal (level 10), V = veteran (level 50). "
  "Coeff = parameter value from Spell4Effects (type 12 = assault power).")
for name, tag, (ncid, nlvl), (vcid, vlvl) in TAGS:
    w(); w(f"## {name}")
    for lab, cid, lvl in (("N", ncid, nlvl), ("V", vcid, vlvl)):
        w(f"- {lab}: Creature2 {cid}, level {lvl}: health {prop(cid,lvl,7):,.0f}, AssaultRating {prop(cid,lvl,35):,.1f}, "
          f"InterruptArmor {prop(cid,lvl,44):g}" + (f" (Override {overrides.get(cid,{}).get(44)})" if 44 in overrides.get(cid, {}) else "")
          + f", damage dealt physical/tech/magic {prop(cid,lvl,141):g}/{prop(cid,lvl,142):g}/{prop(cid,lvl,143):g}")
    w()
    w("| Spell4 | Spell | Timing | Telegraph | Kind | Coeff | Base N | Base V | Caster | Description |")
    w("|---|---|---|---|---|---|---|---|---|---|")
    rx = re.compile(r"\b" + tag + r"\b")
    ids = sorted(i for i, s in spells.items() if rx.search(s.get("description", "") or ""))
    for sid in ids:
        s = spells[sid]
        desc = s.get("description", "")
        helper = next(((cids, hn) for pat, cids, hn in HELPER if re.search(pat, desc)), None)
        casters = {"N": (ncid, nlvl), "V": (vcid, vlvl)}
        who = "Boss"
        if helper:
            casters = {"N": (helper[0][0], nlvl), "V": (helper[0][1], vlvl)}
            who = helper[1]
        cast = s.get("cast_time", 0) or 0
        chan = s.get("channel_max_time", 0) or 0
        timing = (f"cast {cast/1000:g} s" if cast else "") + (f" channel {chan/1000:g} s" if chan else "")
        shapes = [x for x in (shape(t) for t in tel.get(sid, [])) if x]
        rows = []
        for e in sorted(effects.get(sid, []), key=lambda e: g(e, "orderIndex")):
            typ = g(e, "effectType")
            if typ not in (5, 8, 10, 12, 0x21, 0x76, 0x8A):
                continue
            d = diff_of(e)
            vals = {}
            for lab in ("N", "V"):
                if d and d != lab:
                    continue
                cid, lvl = casters[lab]
                val, raw, cap, tgt = effect_value(cid, lvl, e)
                vals[lab] = (val, tgt)
            tick, dur = g(e, "tickTime"), g(e, "durationTime")
            ticks = int(dur // tick) if tick and dur else 0
            kind = DT.get(4 if typ in (10, 0x76) else g(e, "damageType"), str(g(e, "damageType"))) + (" DoT" if tick else "")
            if typ == 0x76: kind = "shield heal"
            if typ == 0x8A: kind += " (shield)"
            coeff = ", ".join(f"T{t}:{v:g}" for t, v in params(e)) or "-"
            def fmt(lab):
                if lab not in vals:
                    return "–"
                val, tgt = vals[lab]
                sfx = "".join(f" + {v*100:g}{n}" for n, v in tgt)
                s = f"{val:,.0f}{sfx}"
                if ticks:
                    s += f" x{ticks} = {val*ticks:,.0f}" + (f" ({tick/1000:g} s/tick)")
                return s
            rows.append((kind, coeff, fmt("N"), fmt("V"), d))
            js.append({"boss": name, "spell4": sid, "desc": desc, "type": typ, "damageType": g(e, "damageType"),
                       "params": params(e), "difficulty": d, "tick_ms": tick, "duration_ms": dur,
                       "N": vals.get("N", (None,))[0], "V": vals.get("V", (None,))[0], "caster": who,
                       "cast_ms": cast, "channel_ms": chan, "telegraphs": shapes})
        if not rows:
            continue
        for kind, coeff, n, v, d in rows:
            w(f"| {sid} | {desc.split(' - ')[-1] if ' - ' in desc else desc} | {timing} | {'; '.join(shapes) or '–'} | {kind} | {coeff} | {n} | {v} | {who} | `{desc}` |")

ap = argparse.ArgumentParser()
ap.add_argument("--out")
ap.add_argument("--json")
a = ap.parse_args()
text = "\n".join(out) + "\n"
if a.out:
    open(a.out, "w", encoding="utf-8").write(text)
else:
    sys.stdout.write(text)
if a.json:
    json.dump(js, open(a.json, "w", encoding="utf-8"), indent=1)
