#!/usr/bin/env python3
"""The Bot Link sample launcher: start bots, run their brains, report what happened.

    export BOTLINK_TOKEN=blt_...            # from the website: Settings, Bot Programs
    ./launcher.py tour                      # one pass over the whole API; exit status 1 if anything failed
    ./launcher.py play --bots 3 --group     # three bots that group up and hunt, for 10 minutes

A launcher is the part of a bot program that is not a brain: it signs in, makes or picks the bots, brings them into
the world, runs a brain for each, and keeps the results. Keeping these apart is what lets one brain be run in many
ways: a few bots for company, a hundred for a load test, the same seed twice to compare two server builds.

Options common to both:

    --url       ws://127.0.0.1:4510/botlink on the server's own machine (the default), or wss://<site>/botlink
                where the operator lets programs in from outside
    --report    write the results as JSON to this file, with the program, the server's world and the times, so
                runs can be compared
    --verbose   print every message sent and received (percepts excepted)

Python 3.10 or later; nothing to install.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from dataclasses import asdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from botlink import Client, Closed  # noqa: E402
from brain import Brain  # noqa: E402
from tour import Tour  # noqa: E402

CLIENT = "botlink-sample/1.0"


def token() -> str:
    # The token is the program's only secret: from the environment, never from the command line (where other
    # users of the machine can read it) and never from a file in a repository.
    value = os.environ.get("BOTLINK_TOKEN", "")
    if not value.startswith("blt_"):
        sys.exit("Set BOTLINK_TOKEN to a token from the website (Settings, Bot Programs).")
    return value


def tour(args) -> int:
    started = time.time()
    steps = Tour(args.url, token(), f"{CLIENT} tour", faction=args.faction, quest=args.quest, keep=args.keep,
                 log=print if args.verbose else None).run()
    counts = {o: sum(1 for s in steps if s.outcome == o) for o in ("pass", "fail", "skip")}
    print(f"\n{counts['pass']} passed, {counts['fail']} failed, {counts['skip']} skipped")
    for step in steps:
        if step.outcome == "fail":
            print(f"  FAIL {step.name}: {step.detail}")
    write(args.report, {"mode": "tour", "client": CLIENT, "started": started, "finished": time.time(),
                        "counts": counts, "steps": [asdict(s) for s in steps]})
    return 1 if counts["fail"] or not counts["pass"] else 0


def play(args) -> int:
    started = time.time()
    client = Client(args.url, token(), f"{CLIENT} play", log=print if args.verbose else None)
    print(f"Signed in to {client.world}; this owner may have {client.limits['online']} bots online")

    # Reuse the owner's bots of this class first: names are never given out twice, so making new ones each run
    # would use up the owner's `owned` limit.
    listed = client.request("list")
    names = [b["character"] for b in listed["bots"] if b["class"] == args.class_name and not b["online"]]
    names = names[: args.bots]
    if len(names) < args.bots:
        spec = {"class": args.class_name, "faction": args.faction}
        made = client.request("create", bots=[spec] * (args.bots - len(names)))
        for result in made["results"]:
            if result["ok"]:
                names.append(result["character"])
            else:
                print("could not make a bot:", result["reason"], result)
    came, refused = client.attach(names)
    for miss in refused:
        print(f"{miss['character']} may not come in: {miss['reason']}")
    if not came:
        return 1

    team = {bot.character for bot in came}
    leader = came[0].character if args.group and len(came) > 1 else None
    brains = {bot.id: Brain(client, bot, team, leader) for bot in came}
    everyone = list(brains.values())  # for the report, after the bots have left
    print("In the world:", ", ".join(sorted(team)), f"(led by {leader})" if leader else "")

    # Results of `do_nowait` arrive in the loop below; each goes to its bot's brain.
    def on_message(m):
        if m.get("op") == "result" and m.get("bot") in brains:
            brains[m["bot"]].result(m)
            client.answers.pop(("result", m["bot"], m["id"]), None)

    def on_detached(bot, m):
        print(f"{bot.character if bot else m['bot']} left the world: {m['reason']}")
        brains.pop(m["bot"], None)

    client.on_message, client.on_detached = on_message, on_detached

    if leader:
        for bot in came[1:]:
            client.do_nowait(came[0], "invite", name=bot.character)

    until, report_at = time.monotonic() + args.minutes * 60, 0.0
    try:
        while brains and time.monotonic() < until:
            client.pump(0.1)
            for brain in list(brains.values()):
                brain.tick()
            if time.monotonic() > report_at:
                report_at = time.monotonic() + 30
                for brain in brains.values():
                    print(brain.report(), flush=True)
    except KeyboardInterrupt:
        print("stopping")
    finally:
        if client.bots:
            client.detach(list(client.bots.values()))
        client.close()

    results = {b.bot.character: {**b.stats, "level": b.bot.level, "xp": b.bot.xp} for b in everyone}
    write(args.report, {"mode": "play", "client": CLIENT, "world": client.world, "started": started,
                        "finished": time.time(), "bots": results})
    return 0


def write(path, data) -> None:
    if path:
        with open(path, "w") as f:
            json.dump(data, f, indent=2)
        print("report:", path)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--url", default="ws://127.0.0.1:4510/botlink")
    parser.add_argument("--report", help="write the results to this JSON file")
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("--faction", default="exile", choices=["exile", "dominion"])
    modes = parser.add_subparsers(dest="mode", required=True)

    t = modes.add_parser("tour", help="one pass over the whole API, as a test")
    t.add_argument("--quest", type=int, help="a quest the first bot may accept by id where it starts")
    t.add_argument("--keep", action="store_true", help="keep the tour's bots instead of deleting them")

    p = modes.add_parser("play", help="bots that hunt, rest, group and answer whispers")
    p.add_argument("--bots", type=int, default=1)
    p.add_argument("--class", dest="class_name", default="warrior",
                   choices=["warrior", "engineer", "esper", "medic", "stalker", "spellslinger"])
    p.add_argument("--group", action="store_true", help="the first bot invites the others and leads")
    p.add_argument("--minutes", type=float, default=10)

    args = parser.parse_args()
    try:
        return tour(args) if args.mode == "tour" else play(args)
    except Closed as closed:
        print(closed)
        return 2
    except (ConnectionError, OSError) as error:
        print("cannot reach Bot Link:", error)
        return 2


if __name__ == "__main__":
    sys.exit(main())
