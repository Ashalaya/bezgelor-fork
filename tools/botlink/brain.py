"""A brain: what a bot does next, decided a few times a second from what it knows.

This is a small, readable player, not a good one. It shows the habits every Bot Link brain needs:

* **Decide from the `Bot`, act with intents.** The brain never parses a message; `botlink.Bot` keeps the picture
  current. Each `tick()` looks at it and sends at most one or two intents.
* **Do not wait on answers in a brain.** With many bots on one connection, a brain sends with `do_nowait` and
  reads results as they come (`result()`), so one slow answer holds up nobody.
* **Respect what the server says.** `throttled` and `quiet` come with `retry_ms`: wait that long. A `parked` bot
  may only move: it stands still. `yield_to_player` means a person is after that creature: find another.
* **Say why.** A `trace` when the plan changes is how the owner and staff understand a bot on the admin pages.

The plan, in order of urgency:

    dead            → resurrect
    a whisper       → answer it (the server tells a person it is a bot if nobody answers in 2 s)
    an invitation   → accept it if it comes from one of our own bots
    a quest item    → accept the quest it starts
    hurt            → stand and rest until the health comes back
    in a group      → a follower stays near the leader and fights what the leader fights
    otherwise       → hunt the nearest creature of its level, loot it, repeat
"""

from __future__ import annotations

import time

from botlink import Bot, Client, flat_distance

REST_BELOW = 0.45  # rest when health is below this share ...
REST_UNTIL = 0.9  # ... until it is back above this
FOLLOW_WITHIN = 12.0  # metres a follower keeps to its leader
MELEE = 3.0  # metres: close enough to hit


class Brain:
    """One bot's brain. `team` is the set of names of the program's own bots, for groups."""

    def __init__(self, client: Client, bot: Bot, team: set[str], leader: str | None = None):
        self.client, self.bot, self.team, self.leader = client, bot, team, leader
        self.target: int | None = None
        self.avoid: dict[int, float] = {}  # creatures to leave alone until then: someone else's, unreachable
        self.busy_until = 0.0  # no new intent before this (a cast, a wait the server asked for)
        self.moving: int | None = None  # the id of the move under way
        self.resting = False
        self.answered: set = set()  # whispers already answered
        self.pending: dict[int, str] = {}  # intent id -> intent, until its result
        self.plan = ""
        self.stats = {"kills": 0, "deaths": 0, "casts": 0, "refused": {}, "quests": 0}
        self.fighting_since = 0.0
        client.state(bot)  # the whole picture once at the start; percepts keep it current

    # -- talking to the server -------------------------------------------------------------------------------

    def do(self, intent: str, **fields) -> None:
        self.pending[self.client.do_nowait(self.bot, intent, **fields)] = intent

    def why(self, plan: str) -> None:
        """A trace when the plan changes, not every tick: traces are for people to read."""
        if plan != self.plan:
            self.plan = plan
            self.client.trace(self.bot, plan)

    def result(self, m: dict) -> None:
        """The answer to one of this brain's intents."""
        intent = self.pending.pop(m["id"], None)
        if m.get("ok"):
            if intent == "cast":
                self.stats["casts"] += 1
            return
        reason = m.get("reason")
        self.stats["refused"][reason] = self.stats["refused"].get(reason, 0) + 1
        if reason in ("throttled", "quiet"):
            self.busy_until = time.monotonic() + m.get("retry_ms", 1000) / 1000
        elif reason in ("yield_to_player", "not_in_view", "too_far") and intent in ("attack", "cast"):
            self.give_up(reason)
        elif reason == "cast_refused" and m.get("why") in ("no_line_of_sight", "no_target"):
            self.give_up(m["why"])
        if intent == "move_to":
            self.moving = None

    def give_up(self, why: str) -> None:
        if self.target:
            self.avoid[self.target] = time.monotonic() + 60
            self.client.trace(self.bot, f"leaves {self.unit_name(self.target)}: {why}")
        self.target = None

    def unit_name(self, guid) -> str:
        return self.bot.units.get(guid, {}).get("name") or "something"

    # -- deciding --------------------------------------------------------------------------------------------

    def tick(self) -> None:
        bot, now = self.bot, time.monotonic()
        self.notice()
        if now < self.busy_until or bot.tier == "parked":
            # Parked: the server asks the bot to stand still (no people near, and the server is busy). Only a
            # move is allowed, and there is nowhere to go.
            if bot.tier == "parked":
                self.why("parked by the server: standing still")
            return
        self.busy_until = now + 0.4
        if bot.dead:
            self.why("dead: resurrecting")
            self.busy_until = now + 5
            return self.do("resurrect")
        if self.answer_whispers() or self.answer_invitation() or self.take_item_quests():
            return
        if self.rest():
            return
        if self.leader and self.leader != bot.character and self.follow():
            return
        self.hunt()

    def notice(self) -> None:
        """Keep the brain's own notes in step with the percepts: kills, deaths, moves that ended."""
        bot = self.bot
        for kind, *values in bot.events:
            if kind in ("arrived", "stopped") and values[0] == self.moving:
                self.moving = None
            elif kind == "dead" and values[1] and values[0] == bot.guid:
                self.stats["deaths"] += 1
                self.target = None
            elif kind == "dead" and values[1] and values[0] == self.target:
                self.stats["kills"] += 1
                self.target = None
                self.do("loot")
            elif kind == "quest" and values[1] == "accepted":
                self.stats["quests"] += 1
        bot.events.clear()  # a long-running brain keeps no history it does not need

    def answer_whispers(self) -> bool:
        for channel, said in self.bot.heard:
            key = (said["from"], said["text"])
            if channel == "whisper" and key not in self.answered:
                self.answered.add(key)
                # Allowed: they whispered first. Say plainly what this is.
                self.do("whisper", to=said["from"], text="I'm a bot. My program is the Bot Link sample.")
                return True
        self.bot.heard.clear()
        return False

    def answer_invitation(self) -> bool:
        name = self.bot.invited_by
        if not name:
            return False
        self.bot.invited_by = None
        mine = name in self.team or name.replace(" [bot]", "") in {n.replace(" [bot]", "") for n in self.team}
        self.why(f"{'joins' if mine else 'declines'} {name}'s group")
        self.do("accept_invite", accept=mine)
        return True

    def take_item_quests(self) -> bool:
        for item in self.bot.items:
            quest = item.get("starts_quest")
            if quest and quest not in self.bot.quests and quest not in self.bot.completed:
                self.why(f"takes quest {quest} from the item in its bags")
                self.do("accept_quest", at=item["at"])
                item["starts_quest"] = None  # once; a refusal shows in the stats
                return True
        return False

    def rest(self) -> bool:
        bot = self.bot
        if bot.in_combat:
            self.resting = False
            return False
        if bot.hp < REST_BELOW:
            self.resting = True
        if self.resting and bot.hp < REST_UNTIL:
            self.why(f"rests: health {bot.hp:.0%}")
            self.busy_until = time.monotonic() + 2
            return True
        self.resting = False
        return False

    def follow(self) -> bool:
        """A follower: fight what the leader fights, else stay near."""
        bot = self.bot
        leader = next((u for u in bot.units.values() if (u.get("name") or "").startswith(self.leader.replace(" [bot]", ""))
                       and u["kind"] == "player"), None)
        if not leader:
            return False
        fight = leader.get("target")
        if fight and fight in bot.units and bot.units[fight]["kind"] == "creature" and bot.units[fight].get("hp"):
            if self.target != fight:
                self.target = fight
                self.why(f"helps {self.leader} against {self.unit_name(fight)}")
            return self.fight()
        if flat_distance(leader["pos"], bot.pos) > FOLLOW_WITHIN and not self.moving:
            self.why(f"follows {self.leader}")
            self.walk_to(leader["pos"], FOLLOW_WITHIN / 2)
        return True

    def hunt(self) -> None:
        bot, now = self.bot, time.monotonic()
        if self.target and not bot.units.get(self.target, {}).get("hp"):
            self.target = None
        if not self.target:
            foe = bot.nearest(lambda u: u["kind"] == "creature" and u.get("stance") != "friendly" and u.get("hp")
                              and u.get("level", 99) <= bot.level + 1 and self.avoid.get(u["guid"], 0) < now
                              and u.get("target") in (None, 0, bot.guid))
            if not foe:
                return self.why("looks for something to hunt")
            self.target, self.fighting_since = foe["guid"], now
            self.why(f"hunts {foe['name']} (level {foe.get('level')}), "
                     f"{flat_distance(foe['pos'], bot.pos):.0f} m away")
        if now - self.fighting_since > 30 and not bot.in_combat:
            return self.give_up("cannot reach it in 30 s")
        self.fight()

    def fight(self) -> bool:
        bot = self.bot
        foe = bot.units.get(self.target)
        if not foe:
            self.target = None
            return False
        if flat_distance(foe["pos"], bot.pos) > MELEE:
            if not self.moving:
                self.walk_to(foe["pos"], MELEE * 0.6)
            return True
        if not bot.in_combat:
            self.do("attack", target=self.target)
        # The first ready ability on the bar. A real brain knows its class's rotation and its resources.
        for slot, spell in sorted(bot.abilities.items()):
            if bot.ready(spell):
                self.do("face", target=self.target)
                self.do("cast", slot=slot, target=self.target)
                self.busy_until = time.monotonic() + 1.0
                break
        return True

    def walk_to(self, pos, within: float) -> None:
        """`move_to` goes at most 200 m in a straight line; farther goals are walked in parts."""
        bot = self.bot
        distance = flat_distance(bot.pos, pos)
        part = min(1.0, 150 / distance, max(0.0, 1 - within / distance))
        self.moving = self.client.do_nowait(bot, "move_to", pos=[h + (t - h) * part for h, t in zip(bot.pos, pos)])
        self.pending[self.moving] = "move_to"

    def report(self) -> str:
        b, s = self.bot, self.stats
        group = f"in a group of {len(b.group['members'])}" if b.group else "alone"
        return (f"{b.character}: level {b.level}, hp {b.hp:.0%}, {s['kills']} kills, {s['deaths']} deaths, "
                f"{s['casts']} casts, {s['quests']} quests, {group}; {self.plan}")
