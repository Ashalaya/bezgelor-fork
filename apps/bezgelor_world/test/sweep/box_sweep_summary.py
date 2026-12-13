"""Print the box sweep's table from its JSON lines report.

    python3 -I apps/bezgelor_world/test/sweep/box_sweep_summary.py tmp/box_sweep.jsonl
"""
import collections
import json
import sys

rows = [json.loads(line) for line in open(sys.argv[1]) if line.strip()]
table = collections.defaultdict(collections.Counter)
for r in rows:
    table[(r["mechanism"], r["kind"])][r["outcome"]] += 1
outcomes = ["opened", "default_roll", "refused", "no_effect"]
print("mechanism | kind | items | " + " | ".join(outcomes))
total = collections.Counter()
for (m, k), c in sorted(table.items(), key=lambda kv: -sum(kv[1].values())):
    total.update(c)
    print(f"{m} | {k} | {sum(c.values())} | " + " | ".join(str(c[o]) for o in outcomes))
print(f"TOTAL | | {sum(total.values())} | " + " | ".join(str(total[o]) for o in outcomes))
