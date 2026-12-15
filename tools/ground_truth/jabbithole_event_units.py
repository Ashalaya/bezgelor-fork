#!/usr/bin/env python3
"""
Public event units from Jabbithole's database (writes
apps/bezgelor_data/priv/data/public_event_units_reference.json).

Usage:
    python3 -I tools/ground_truth/jabbithole_event_units.py JABBITHOLE_SQL [--data-dir DIR] [--out FILE]
    python3 -I tools/ground_truth/jabbithole_event_units.py JABBITHOLE_SQL --check

JABBITHOLE_SQL is the PostgreSQL dump of Jabbithole's database (the "data reloaded" users' copy,
jabbithole-data-reloaded-users-free.sql, about 650 MB), or extracts of it holding the same COPY blocks;
only its public_events, public_event_creatures and creatures tables are read. --data-dir is the
extracted client tables (BEZGELOR_DATA_DIR: creatures_part*.json, texts.json); the captured spawns come
from apps/bezgelor_data/priv/data/creature_spawns.json.

The client tables say what a public event's objectives are, but an Exterminate or
KillEventObjectiveUnit objective often names no creature ("Clear out the cavern"), so
tools/research/open_world_events.py cannot tell which units the event is about. Jabbithole recorded,
from players' addons, the creatures that took part in each event (public_event_creatures; an event's
game_id is its PublicEvent id). Jabbithole identifies a creature by name and world, not by Creature2
id, so each is matched as tools/ground_truth/jabbithole_scan_targets.py does: to the Creature2 rows of
that name captured in that world, else the only Creature2 row of that name; anything else is listed
under "unresolved" with no id. (Jabbithole's creature_or_object flag does not tell units from objects:
eggs and capsules carry the same value as fighters.)

open_world_events.py reads them for an event-unit objective whose text names no creature
(provenance: reference, the ids derived by name).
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
OUT = DATA / "public_event_units_reference.json"
TABLES = ("public_events", "public_event_creatures", "creatures")


def read_dump(paths):
    """The rows of TABLES from pg_dump COPY blocks (one dump or several extracts): {table: [dict]}."""
    tables = {t: [] for t in TABLES}
    for path in paths:
        table, cols = None, None
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if table is None:
                    m = re.match(r"COPY (\w+) \((.*)\) FROM stdin;", line)
                    if m and m.group(1) in tables:
                        table, cols = m.group(1), [c.strip() for c in m.group(2).split(",")]
                    continue
                if line.startswith("\\."):
                    table = None
                    continue
                tables[table].append(dict(zip(cols, line.rstrip("\n").split("\t"))))
    return tables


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
    return by_name


def build(dump, data_dir):
    by_name = client(data_dir)
    spawned = collections.defaultdict(set)
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for s in zone["creature_spawns"]:
            spawned[zone["world_id"]].add(s["creature_id"])

    events = {r["id"]: int(r["game_id"]) for r in dump["public_events"] if r.get("game_id", "").isdigit()}
    creatures = {r["id"]: r for r in dump["creatures"]}
    listed = collections.defaultdict(set)
    for r in dump["public_event_creatures"]:
        if r.get("enabled") == "t" and r["public_event_id"] in events:
            listed[events[r["public_event_id"]]].add(r["creature_id"])

    out = {}
    for event in sorted(listed):
        found, unresolved = set(), set()
        for jid in listed[event]:
            c = creatures.get(jid)
            if not c:
                continue
            name = c["name"].strip()
            world = int(c["worldid"]) if c.get("worldid", "\\N").isdigit() else None
            rows = by_name.get(name.lower(), set())
            here = {cid for cid in rows if world is not None and cid in spawned[world]}
            ids = here or (rows if len(rows) == 1 else set())
            if not ids:
                unresolved.add(f"{name} (world {world})")
            else:
                found |= ids
        out[str(event)] = {"creatures": sorted(found), "unresolved": sorted(unresolved)}
    return {
        "_comment": ("Public event units recorded by Jabbithole (public_event_creatures), matched to Creature2 by name "
                     "and world; written by tools/ground_truth/jabbithole_event_units.py, do not edit. Read by "
                     "tools/research/open_world_events.py for an event-unit objective whose text names no creature."),
        "provenance": "reference",
        "events": out,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump", nargs="+")
    ap.add_argument("--data-dir", default=os.environ.get("BEZGELOR_DATA_DIR",
                    os.path.expanduser("~/.local/share/bezgelor/data")))
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--check", action="store_true", help="fail when the committed file is stale")
    a = ap.parse_args()
    result = build(read_dump(a.dump), a.data_dir)
    text = json.dumps(result, indent=1, ensure_ascii=False) + "\n"
    if a.check:
        if open(a.out).read() != text:
            sys.exit(f"{a.out} is stale: run tools/ground_truth/jabbithole_event_units.py")
        print(f"{a.out} is current")
        return
    open(a.out, "w").write(text)
    e = result["events"]
    print(f"wrote {a.out}: {len(e)} events, {sum(len(v['creatures']) for v in e.values())} creatures, "
          f"{sum(len(v['unresolved']) for v in e.values())} unresolved names")


if __name__ == "__main__":
    main()
