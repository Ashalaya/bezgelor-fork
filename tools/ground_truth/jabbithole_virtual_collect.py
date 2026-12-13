#!/usr/bin/env python3
"""
The creatures Jabbithole recorded for quests whose VirtualCollect objectives name no unit (writes
apps/bezgelor_data/priv/data/virtual_collect_reference.json).

Usage:
    python3 -I tools/ground_truth/jabbithole_virtual_collect.py JABBITHOLE_SQL [--data-dir DIR] [--out FILE]
    python3 -I tools/ground_truth/jabbithole_virtual_collect.py JABBITHOLE_SQL --check

JABBITHOLE_SQL is the PostgreSQL dump of Jabbithole's database (the "data reloaded" users' copy,
jabbithole-data-reloaded-users-free.sql); only its quests, quest_creatures and creatures tables are
read. --data-dir is the extracted client tables (BEZGELOR_DATA_DIR: quests.json, quest_objectives.json,
creatures_part*.json, texts.json); the captured spawns come from
apps/bezgelor_data/priv/data/creature_spawns.json.

A VirtualCollect objective (QuestObjective type 32) names a virtual item in `data`; its units are its
TargetGroup (targetGroupIdRewardPane) or the creatures its text names. 70 or so objectives that quests
hold have neither, and the client tables say nothing else about where their item comes from.
Jabbithole recorded, from players' addons, the creatures each quest involved (quest_creatures; a
quest's game_id is its Quest2 id). For each such objective whose quest Jabbithole lists creatures for,
the file holds them: those Jabbithole calls creatures (creature_or_object 1) are killed for the item,
the objects (0) are used. Jabbithole identifies a creature by name and world, not by Creature2 id, so
each is matched to the Creature2 rows of that name captured in that world, or to the one Creature2 row
of that name; any other name is left out (the run counts them).

`BezgelorWorld.Quest.ObjectiveRules` counts a kill or a use of these units for the objective
(provenance: reference, the ids derived by name). The quest's creatures are not tied to one objective
in Jabbithole: a quest with several such objectives gives each the same units.
"""
import argparse
import collections
import glob
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "apps/bezgelor_data/priv/data"
OUT = DATA / "virtual_collect_reference.json"
TABLES = ("quests", "quest_creatures", "creatures")
VIRTUAL_COLLECT = 32
OBJECTIVE_KEYS = ("objective0", "objective01", "objective02", "objective03", "objective04", "objective05")
TEXT_UNIT = re.compile(r"\$[mp]?\(?creature=\d+")


def read_dump(path):
    """The rows of TABLES from a pg_dump's COPY blocks: {table: [dict]}."""
    tables = {t: [] for t in TABLES}
    table, cols = None, None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if table is None:
                m = re.match(r"COPY (\w+) \((.*)\) FROM stdin;", line)
                if m and m.group(1) in tables:
                    table, cols = m.group(1), [c.strip().strip('"') for c in m.group(2).split(",")]
                continue
            if line.startswith("\\."):
                table = None
                continue
            tables[table].append(dict(zip(cols, line.rstrip("\n").split("\t"))))
    return tables


def load(data_dir, name):
    d = json.load(open(os.path.join(data_dir, name)))
    return d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))


def client(data_dir):
    texts = json.load(open(os.path.join(data_dir, "texts.json")))
    texts = texts.get("texts", texts)
    by_name = collections.defaultdict(set)
    for f in sorted(glob.glob(os.path.join(data_dir, "creatures_part*.json"))):
        d = json.load(open(f))
        rows = d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))
        for r in rows:
            name = texts.get(str(r.get("localizedTextIdName") or 0), "").strip().lower()
            if name:
                by_name[name].add(r["ID"])

    held = {}
    for q in load(data_dir, "quests.json"):
        for k in OBJECTIVE_KEYS:
            if q.get(k):
                held[q[k]] = q["ID"]

    objectives = collections.defaultdict(list)
    for o in load(data_dir, "quest_objectives.json"):
        if o.get("type") != VIRTUAL_COLLECT or o.get("targetGroupIdRewardPane") or o["ID"] not in held:
            continue
        text = " ".join(texts.get(str(o.get(k) or 0), "") for k in ("localizedTextIdFull", "localizedTextIdShort"))
        if not TEXT_UNIT.search(text):
            objectives[held[o["ID"]]].append(o["ID"])
    return by_name, objectives


def build(dump, data_dir):
    by_name, objectives = client(data_dir)
    spawned = collections.defaultdict(set)
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for s in zone["creature_spawns"]:
            spawned[zone["world_id"]].add(s["creature_id"])

    quests = {r["id"]: int(r["game_id"]) for r in dump["quests"] if r.get("game_id", "").isdigit()}
    creatures = {r["id"]: r for r in dump["creatures"]}
    listed = collections.defaultdict(set)
    for r in dump["quest_creatures"]:
        if r.get("enabled") == "t" and r["quest_id"] in quests:
            listed[quests[r["quest_id"]]].add(r["creature_id"])

    out, unresolved_total = {}, 0
    for quest in sorted(objectives):
        kill, use, unresolved = set(), set(), set()
        for jid in listed.get(quest, ()):
            c = creatures.get(jid)
            if not c:
                continue
            name = c["name"].strip()
            world = int(c["worldid"]) if c.get("worldid", "\\N").isdigit() else None
            rows = by_name.get(name.lower(), set())
            here = {cid for cid in rows if world is not None and cid in spawned[world]}
            found = here or (rows if len(rows) == 1 else set())
            if not found:
                unresolved.add(f"{name} (world {world})")
            elif c.get("creature_or_object") == "1":
                kill |= found
            else:
                use |= found
        unresolved_total += len(unresolved)
        if kill or use:
            for objective in objectives[quest]:
                out[str(objective)] = {"quest": quest, "kill": sorted(kill), "use": sorted(use)}
    return {
        "_comment": ("Units of VirtualCollect objectives that name none: the creatures Jabbithole recorded for the "
                     "objective's quest (quest_creatures), matched to Creature2 by name and world; written by "
                     "tools/ground_truth/jabbithole_virtual_collect.py, do not edit. Read by "
                     "BezgelorWorld.Quest.ObjectiveRules (kill: killed for the item; use: used for it)."),
        "provenance": "reference",
        "objectives": dict(sorted(out.items(), key=lambda kv: int(kv[0]))),
    }, unresolved_total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("--data-dir", default=os.environ.get("BEZGELOR_DATA_DIR",
                    os.path.expanduser("~/.local/share/bezgelor/data")))
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--check", action="store_true", help="fail when the committed file is stale")
    a = ap.parse_args()
    result, unresolved = build(read_dump(a.dump), a.data_dir)
    text = json.dumps(result, indent=1, ensure_ascii=False) + "\n"
    if a.check:
        if open(a.out).read() != text:
            sys.exit(f"{a.out} is stale: run tools/ground_truth/jabbithole_virtual_collect.py")
        print(f"{a.out} is current")
        return
    open(a.out, "w").write(text)
    o = result["objectives"]
    print(f"wrote {a.out}: {len(o)} objectives, {len({v['quest'] for v in o.values()})} quests, "
          f"{unresolved} unresolved names")


if __name__ == "__main__":
    main()
