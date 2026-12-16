"""The tour: one pass over the whole of Bot Link, as a guide and as an end-to-end test.

Each step below uses one part of the protocol, says in a comment what it shows, and records what happened:

    pass   the server answered as bot-link.md says it should
    fail   it did not (a bug in the server, in this program, or in the documentation)
    skip   the world gave no chance to try it here (no creature in reach, no vendor near ...), with the reason

Two kinds of step:

* **Answers.** The server must answer every request, and refuse what is wrong with the documented reason. These
  do not depend on where the bots stand, so they must pass on any server.
* **The world.** Fighting, talking, buying and quests need something in reach. The tour looks around, uses what
  is there, and skips what is not. A step that depends on the world passes when the server answered and the
  percepts that should follow did.

The tour makes its own two bots, and deletes them at the end, so it can be run again and again on a test server
without filling the owner's limits. Run it with `launcher.py tour`.
"""

from __future__ import annotations

import time
import traceback
from dataclasses import dataclass, field

from botlink import BAGS, Bot, Client, Closed, flat_distance


@dataclass
class Step:
    name: str
    outcome: str  # pass, fail or skip
    detail: str = ""


@dataclass
class Tour:
    url: str
    token: str
    client_name: str = "botlink-sample-tour/1"
    faction: str = "exile"
    quest: int | None = None  # a quest the first bot may accept by id, if the launcher knows one for where it starts
    keep: bool = False  # keep the tour's bots instead of deleting them at the end
    log: object = None
    steps: list = field(default_factory=list)

    # -- recording -------------------------------------------------------------------------------------------

    def check(self, name: str, passed: bool, detail: str = "") -> bool:
        self.steps.append(Step(name, "pass" if passed else "fail", detail))
        print(f"  {'ok  ' if passed else 'FAIL'} {name}{': ' + detail if detail else ''}", flush=True)
        return passed

    def skip(self, name: str, why: str) -> None:
        self.steps.append(Step(name, "skip", why))
        print(f"  skip {name}: {why}", flush=True)

    def refused(self, name: str, result, reason: str) -> bool:
        """A step that must be refused, with this reason."""
        return self.check(name, not result.ok and result.reason == reason, f"got {result.reason or 'ok'}")

    def answered(self, name: str, result) -> bool:
        """A step whose answer may be yes or a refusal from the game: either is the server doing its job."""
        return self.check(name, result.ok or result.reason not in (None, "invalid", "unknown_intent"),
                          result.reason or result["state"] or "ok")

    # -- the tour --------------------------------------------------------------------------------------------

    def run(self) -> list[Step]:
        try:
            self._run()
        except Closed as closed:
            self.check("the connection stays open", False, closed.reason)
        except Exception as error:  # a broken step must not hide the report of the others
            self.check("the tour runs to the end", False, f"{error!r}")
            traceback.print_exc()
        return self.steps

    def _run(self) -> None:
        print("Signing in")
        client = Client(self.url, self.token, self.client_name, log=self.log)
        self.check("hello is answered with welcome", bool(client.session), f"world {client.world}")
        self.check("welcome gives the owner's limits", {"online", "owned", "intents_per_s"} <= set(client.limits),
                   str(client.limits))

        print("Requests")
        self._requests(client)
        a, b = self._make_bots(client)
        if not (a and b):
            return
        try:
            print("Asking about a bot")
            self._asking(client, a)
            print("Moving")
            self._moving(client, a)
            print("Fighting")
            self._fighting(client, a)
            print("People, shops and things")
            self._talking_to_units(client, a)
            print("Bags")
            self._bags(client, a)
            print("Quests")
            self._quests(client, a)
            print("Chat")
            self._chat(client, a, b)
            print("Groups")
            self._groups(client, a, b)
            print("Rules every bot keeps")
            self._rules(client, a)
            print("Losing the connection")
            client = self._reconnect(client, a, b)
        finally:
            print("Leaving")
            self._leave(client)

    # -- requests that need no bot ---------------------------------------------------------------------------

    def _requests(self, client: Client) -> None:
        # `ping` is answered with `pong` and the same ref: a program's own check that the link is alive. (The
        # WebSocket pings the server sends are answered by the socket itself.)
        pong = client.request("ping")
        self.check("ping is answered with pong", pong["op"] == "pong")

        # A mistake of the program's is answered with `error` and the ref, never with silence. Ten a second
        # close the connection (`too_many_errors`), so a program must not loop on one.
        wrong = client.request("fly")
        self.check("an unknown op is answered with error unknown_op",
                   wrong["op"] == "error" and wrong["reason"] == "unknown_op", wrong.get("reason", wrong["op"]))

        # `list`: the owner's bots on this realm, in the world or not.
        listed = client.request("list")
        self.check("list answers with the owner's bots", listed["op"] == "list", f"{len(listed['bots'])} bots")

        # `create` refuses what cannot be made, per bot, in order, without failing the others.
        made = client.request("create", bots=[{"class": "bard", "faction": self.faction}])
        result = made["results"][0] if made.get("results") else {}
        self.check("create refuses an unknown class", made["op"] == "created" and not result.get("ok"),
                   result.get("reason", ""))

    def _make_bots(self, client: Client) -> tuple[Bot | None, Bot | None]:
        # `create` takes up to 100 bots at once. `class` and `faction` are required; `race`, `sex`, `path` and
        # `start` are chosen at random when left out. The server picks the names, which always end in " [bot]".
        # Here: a soldier and a scientist, of two races, so path-specific behaviour can be tried.
        races = {"exile": ("human", "aurin"), "dominion": ("cassian", "mechari")}[self.faction]
        wanted = [
            {"class": "warrior", "faction": self.faction, "race": races[0], "path": "soldier"},
            {"class": "esper", "faction": self.faction, "race": races[1], "path": "scientist"},
        ]
        ref = client.ref()
        made = client.request("create", ref=ref, bots=wanted)
        results = made.get("results", [])
        if not self.check("create makes two bots", made["op"] == "created" and all(r["ok"] for r in results),
                          str([r.get("character", r.get("reason")) for r in results])):
            return None, None
        self.check("a created bot is described as asked",
                   (results[0]["race"], results[0]["path"], results[1]["class"]) == (races[0], "soldier", "esper"),
                   str(results[0]))
        self.names = [r["character"] for r in results]

        # The same ref again gets the first answer again, and makes nothing: so a program that lost the
        # connection while it waited can simply ask again.
        again = client.request("create", ref=ref, bots=wanted)
        self.check("create with the same ref makes nothing new",
                   [r.get("character") for r in again.get("results", [])] == self.names)

        # `attach` brings them in. Logins are paced, so the answer is `queued` first, then `attached` for each.
        came, refused = client.attach(self.names)
        if not self.check("attach brings both bots in", len(came) == 2, str(refused)):
            return None, None
        a, b = sorted(came, key=lambda bot: self.names.index(bot.character))
        self.check("attached says where the bot is", a.guid > 0 and a.world > 0, f"world {a.world} at {a.pos}")

        # A bot already in the world cannot be attached twice.
        queued = client.request("attach", bots=[{"character": a.character}])
        why = [r["reason"] for r in queued.get("refused", [])]
        self.check("attaching a bot twice is refused already_attached", why == ["already_attached"], str(why))

        # A level above the owner's own highest character is refused: bots never outrank their owner.
        queued = client.request("create", bots=[{"class": "warrior", "faction": self.faction, "level": 50}])
        r = queued.get("results", [{}])[0]
        if r.get("ok"):
            self.extra = r["character"]  # the owner has a level 50; delete the extra bot at the end
            self.skip("a level above the owner's is refused", "the owner has a character of level 50")
        else:
            self.check("a level above the owner's is refused", r.get("reason") == "level_above_owner",
                       r.get("reason", ""))
        return a, b

    # -- asking about a bot ----------------------------------------------------------------------------------

    def _asking(self, client: Client, a: Bot) -> None:
        # `state`: what the bot's client holds, at once. A program asks for it when it starts, and whenever it
        # is unsure of something; percepts keep it current in between.
        answer = client.state(a)
        state = answer.get("state", {})
        self.check("state gives self, units, quests, items, abilities and group",
                   {"self", "units", "quests", "items", "abilities", "group"} <= set(state), ",".join(state))
        self.check("the bot has abilities on its bar", bool(a.abilities), str(a.abilities))

        # `subscribe`: only these percept kinds from now on. Here the bot hears only its own position for two
        # seconds, then everything again (no kinds: all).
        client.subscribe(a, ["pos"])
        client.pump(1.0)
        a.events.clear()
        client.do(a, "move_to", pos=[a.pos[0] + 2, a.pos[1], a.pos[2]])
        client.pump(1.5)
        kinds = {p[0] for p in a.events}
        client.subscribe(a)
        self.check("subscribe narrows the percepts to the kinds asked", kinds <= {"pos"}, str(kinds))

        # `trace`: a line on why the bot does what it does. Nothing answers it; staff and the owner see it.
        client.errors.clear()
        client.trace(a, "the sample tour: checking every part of Bot Link")
        client.pump(0.5)
        self.check("trace is taken without an error", not client.errors, str(client.errors[-1:]))

        # `do` for a bot that is not this connection's is an `error`, not a `result`.
        client.send({"op": "do", "bot": "b-nobody", "id": 999, "intent": "stop"})
        client.pump(0.5)
        self.check("an intent for an unknown bot is answered with error no_such_bot",
                   any(e.get("reason") == "no_such_bot" for e in client.errors))
        client.errors.clear()

    # -- moving ----------------------------------------------------------------------------------------------

    def _moving(self, client: Client, a: Bot) -> None:
        start = list(a.pos)

        # `face`: by an angle (radians) or towards a unit.
        self.check("face by an angle is sent", client.do(a, "face", yaw=1.0).ok)

        # `move_to`: up to 200 m in a straight line; the server has no pathfinding, so a program steers around
        # what is in the way itself. The answer says "moving" with an estimate; `arrived` follows, with the id.
        to = [start[0] + 6, start[1], start[2]]
        moving = client.do(a, "move_to", pos=to)
        if self.check("move_to is answered with moving and eta_ms", moving.ok and moving["state"] == "moving",
                      str(moving.raw)):
            id = moving["id"]
            try:
                client.wait_for(lambda m: ["arrived", id] in a.events, 10, "no arrived")
                self.check("arrived follows a move", True, f"now {flat_distance(a.pos, to):.1f} m from the goal")
            except TimeoutError:
                self.check("arrived follows a move", False, "nothing within 10 s")

        # `move_to` with `run: false` walks. `stop` ends a move: `stopped` with the move's id and why.
        moving = client.do(a, "move_to", pos=start, run=False)
        client.pump(0.5)
        stop = client.do(a, "stop")
        client.pump(0.5)
        why = [p[2] for p in a.seen("stopped") if p[1] == moving["id"]]
        self.check("stop ends a move: stopped, why stop", stop.ok and why == ["stop"], str(why))

        # Further than 200 m is refused, with the limit.
        far = client.do(a, "move_to", pos=[start[0] + 500, start[1], start[2]])
        self.check("a move beyond 200 m is refused too_far", not far.ok and far.reason == "too_far"
                   and far["max"] == 200.0, str(far.raw))

        # A position that is not three numbers is `invalid`, with the field.
        bad = client.do(a, "move_to", pos="home")
        self.refused("a bad position is refused invalid", bad, "invalid")
        client.do(a, "move_to", pos=start)
        client.pump(2)

    # -- fighting --------------------------------------------------------------------------------------------

    def _fighting(self, client: Client, a: Bot) -> None:
        # Slot 47 is the end of the bar, which no new character fills.
        self.refused("casting from an empty slot is refused empty_slot", client.do(a, "cast", slot=47), "empty_slot")

        # `target` a unit by its guid; null clears it. A unit not in view is refused: a bot knows only what its
        # client sees.
        self.refused("targeting a unit not in view is refused not_in_view",
                     client.do(a, "target", target=1), "not_in_view")
        self.check("clearing the target is sent", client.do(a, "target", target=None).ok)

        # A creature to fight: hostile or neutral, alive, not above the bot's level, and nobody else's. If there is
        # none in view, look around: walk out up to 150 m in each of four directions, and come back. (A real brain
        # knows the map from its own data; Bot Link tells a bot only what its client sees.)
        def fair(u):
            return (u["kind"] == "creature" and u.get("stance") != "friendly" and u.get("hp")
                    and u.get("level", 99) <= a.level + 1)

        home = list(a.pos)
        foe = a.nearest(fair)
        for dx, dz in ((150, 0), (0, 150), (-150, 0), (0, -150)):
            if foe:
                break
            client.trace(a, "looks for a creature to fight")
            self._walk_to(client, a, [home[0] + dx, home[1], home[2] + dz], 5)
            client.pump(1)
            foe = a.nearest(fair)
            if not foe:
                self._walk_to(client, a, home, 5)
        if not foe:
            seen = sorted({(u.get("name"), u.get("level"), u.get("stance")) for u in a.units.values()
                           if u["kind"] == "creature"}, key=str)[:8]
            for name in ("attack", "a cast at a creature", "damage percepts", "loot"):
                self.skip(name, f"no creature of the bot's level within 150 m of the start; in view: {seen}")
            return
        client.trace(a, f"fights {foe['name']} to show attack, cast and loot")
        self.check("target a creature in view", client.do(a, "target", target=foe["guid"]).ok, foe["name"])
        self.check("face a unit", client.do(a, "face", target=foe["guid"]).ok)

        # Walk up to it: `move_to` its position, stopping a little short.
        self._walk_to(client, a, foe["pos"], 2.5)

        # `attack`: select it and start the default attack. The bot leaves alone any creature a person is
        # after (`yield_to_player`): that is a rule of the server's, not of this program's.
        attack = client.do(a, "attack", target=foe["guid"])
        if attack.reason == "yield_to_player":
            self.skip("attack", "a person is after this creature")
            return
        self.check("attack is sent", attack.ok, attack.reason or "")

        # `cast` by action bar slot: the client never names a spell. The answer waits for the server: ok with
        # the cast's number, or `cast_refused` with `why` (cooldown, no_resource, no_line_of_sight ...).
        casts = 0
        until = time.monotonic() + 25
        while time.monotonic() < until and a.units.get(foe["guid"], {}).get("hp", 0) and not a.dead:
            for slot, spell in sorted(a.abilities.items()):
                if not a.ready(spell):
                    continue
                cast = client.do(a, "cast", slot=slot, target=foe["guid"])
                casts += 1
                if casts == 1:
                    self.answered("a cast at a creature is answered", cast)
                if cast.reason == "cast_refused":
                    a.events.append(["cast_refused", cast["why"]])
                elif cast.reason == "throttled":
                    client.pump(cast["retry_ms"] / 1000)
                client.pump(0.3)
            client.pump(0.5)
        self.check("damage percepts arrive in a fight", bool(a.seen("damage")), f"{len(a.seen('damage'))} seen")
        if a.units.get(foe["guid"], {}).get("dead") or not a.units.get(foe["guid"], {}).get("hp", 1):
            # `loot`: take everything near that is the bot's. `looted` percepts follow for what it got.
            self.check("loot is sent", client.do(a, "loot").ok)
            client.pump(2)
        else:
            self.skip("loot", "the fight did not end in 25 s")
        if a.dead:
            # `resurrect`: at a dead bot's own choice; `resurrect` percepts say what it would cost and when.
            self.answered("a dead bot can resurrect", client.do(a, "resurrect"))
            client.pump(5)

    # -- people, shops and things ----------------------------------------------------------------------------

    def _talking_to_units(self, client: Client, a: Bot) -> None:
        # Buying and selling need a shop open: before any, `no_vendor`.
        self.refused("buying with no shop open is refused no_vendor", client.do(a, "buy", index=0), "no_vendor")

        # `activate`: use an object, a gathering node or a quest thing, as a click on it does. Like a cast, the
        # answer waits for the server. A node a person stands at is left to them (`yield_to_player`).
        self.refused("activating a unit not in view is refused not_in_view",
                     client.do(a, "activate", target=1), "not_in_view")
        thing = a.nearest(lambda u: u["kind"] in ("node", "object") and flat_distance(u["pos"], a.pos) < 60)
        if thing:
            self._walk_to(client, a, thing["pos"], 2.5)
            self.answered("activate an object or a node", client.do(a, "activate", target=thing["guid"]))
        else:
            self.skip("activate an object or a node", "no object or node within 60 m")
        friends = sorted(
            (u for u in a.units.values() if u["kind"] == "creature" and u.get("stance") == "friendly"
             and flat_distance(u["pos"], a.pos) < 80),
            key=lambda u: flat_distance(u["pos"], a.pos),
        )
        if not friends:
            for name in ("interact", "a vendor's shop", "buy", "sell"):
                self.skip(name, "no friendly unit within 80 m")
            return
        # `interact`: talk to a unit, as a right click does. The server may open a dialog (`dialog` percept),
        # offer quests, or say no (`refused` with the game's error number). `as: "vendor"` opens a shop instead.
        # The body checks distance as the client does: walk close first.
        for unit in friends[:6]:
            self._walk_to(client, a, unit["pos"], 3)
            talk = client.do(a, "interact", target=unit["guid"])
            client.pump(1)
            if not any(s for s in self.steps if s.name == "interact"):
                self.check("interact", talk.ok, unit["name"])
            client.do(a, "interact", target=unit["guid"], **{"as": "vendor"})
            client.pump(1.5)
            if a.vendor == unit["guid"] and a.vendor_items:
                break
            a.vendor, a.vendor_items = None, []  # no shop here (or an empty one): try the next
        if a.vendor is None:
            for name in ("a vendor's shop", "buy", "sell"):
                self.skip(name, "none of the six nearest friendly units has a shop")
            return
        self.check("a vendor's shop opens: vendor percept with its items", True,
                   f"{self.unit_name(a, a.vendor)}: {len(a.vendor_items)} items")
        # `buy` by the shop's index; `count` defaults to 1. An `item` percept follows if it was bought.
        before = len(a.seen("item"))
        cheap = a.vendor_items[0]
        bought = client.do(a, "buy", index=cheap["index"], count=1)
        client.pump(1.5)
        got = a.seen("item")[before:]
        self.check("buy is sent", bought.ok, bought.reason or "")
        if got:
            item = got[-1][1]
            self.check("a bought item arrives in the bags", True, str(item))
            # `sell` by the place in the bags.
            self.check("sell is sent", client.do(a, "sell", at=item["at"]).ok)
        else:
            self.skip("sell", "nothing was bought (no money for it?)")

    # -- bags ------------------------------------------------------------------------------------------------

    def _bags(self, client: Client, a: Bot) -> None:
        client.state(a)
        empty = [BAGS, a.free_bag_index()]
        # Every intent on an item names its place, `at`, as `state` gives it: [1, index] in the bags.
        self.refused("using an empty bag place is refused no_such_item", client.do(a, "use_item", at=empty),
                     "no_such_item")
        self.refused("equipping from an empty bag place is refused no_such_item",
                     client.do(a, "equip", at=empty, slot=2), "no_such_item")
        usable = next((i for i in a.items if i["at"][0] == BAGS and not i.get("starts_quest")), None)
        if usable:
            # `use_item`: as a click in the bags. The answer waits for the server, like a cast.
            self.answered("use_item on an item in the bags is answered", client.do(a, "use_item", at=usable["at"]))
        else:
            self.skip("use_item", "nothing in the bags")

    # -- quests ----------------------------------------------------------------------------------------------

    def _quests(self, client: Client, a: Bot) -> None:
        # The quest intents need a quest that exists in the bot's log.
        self.refused("turn_in of a quest the bot has not got is refused no_such_quest",
                     client.do(a, "turn_in", quest=1), "no_such_quest")
        self.refused("abandon of a quest the bot has not got is refused no_such_quest",
                     client.do(a, "abandon", quest=1), "no_such_quest")

        # A quest an item starts ("Use to start quest"): the item has `starts_quest` in `state` and in the
        # `item` percept. Using it is refused with the quest id; `accept_quest` with the item's `at` takes it.
        client.state(a)
        starter = next((i for i in a.items if i.get("starts_quest")), None)
        if starter:
            used = client.do(a, "use_item", at=starter["at"])
            self.check("use_item on an item that starts a quest is refused starts_quest, with the quest",
                       used.reason == "starts_quest" and used["quest"] == starter["starts_quest"], str(used.raw))
            self._accept(client, a, "accept_quest from an item", starter["starts_quest"], at=starter["at"])
        else:
            self.skip("accept_quest from an item", "no item that starts a quest in the bags")

        # `accept_quest` by id: as the quest giver's window does. The server checks everything a player would
        # need (level, faction, prerequisites); a quest the bot may not have is answered `no_answer`, as the
        # server sends nothing then.
        if self.quest:
            self._accept(client, a, "accept_quest by id", self.quest)
        else:
            self.skip("accept_quest by id", "no --quest given for where the bots start")

    def _accept(self, client: Client, a: Bot, name: str, quest: int, **fields) -> None:
        took = client.do(a, "accept_quest", quest=quest, **fields)
        client.pump(1)
        if self.check(name, took.ok and quest in a.quests, f"quest {quest}: {took.reason or 'accepted'}"):
            # `abandon` gives it back: a `quest` percept with the state "gone" follows.
            gone = client.do(a, "abandon", quest=quest)
            client.pump(1)
            self.check(f"abandon after {name}", gone.ok and quest not in a.quests, gone.reason or "")

    # -- chat ------------------------------------------------------------------------------------------------

    def _chat(self, client: Client, a: Bot, b: Bot) -> None:
        # `say` near the bot. A bot is quiet by rule: one line near it every 5 minutes, so the second line is
        # refused `quiet` with `retry_ms`. Lines starting with "/" or "!" are commands, which are for people.
        said = client.do(a, "say", text="Hello from the Bot Link sample.")
        self.check("say is sent", said.ok, said.reason or "")
        self.refused("a second line within 5 minutes is refused quiet", client.do(a, "say", text="again"), "quiet")
        self.refused("a chat command is refused invalid", client.do(b, "say", text="/dance"), "invalid")
        self.refused("a global channel is refused channel_off", client.do(b, "say", text="hi", channel="zone"),
                     "channel_off")

        # `whisper`: only to somebody who whispered to the bot in the last 10 minutes, so a bot never starts a
        # conversation with a person (or with another bot). Unasked, it is refused `not_spoken_to`.
        self.refused("a whisper to somebody who did not whisper first is refused not_spoken_to",
                     client.do(b, "whisper", to=a.character, text="psst"), "not_spoken_to")

        # `emote`: by the game's emote id, optionally at a unit.
        self.check("emote is sent", client.do(b, "emote", emote=1).ok)

    # -- groups ----------------------------------------------------------------------------------------------

    def _groups(self, client: Client, a: Bot, b: Bot) -> None:
        self.refused("accept_invite with no invitation is refused no_invitation",
                     client.do(b, "accept_invite"), "no_invitation")
        self.refused("leave_group outside a group is refused no_group", client.do(b, "leave_group"), "no_group")
        # A bot asks only bots into its group: a person is never pestered by one.
        self.refused("inviting a person is refused not_a_bot", client.do(a, "invite", name="Somebody"), "not_a_bot")

        # `invite` another bot by name; it hears `invited` and answers with `accept_invite` (accept false:
        # decline). Both then see a `group` percept with the leader and the members.
        self.check("invite a bot", client.do(a, "invite", name=b.character).ok)
        try:
            client.wait_for(lambda m: b.invited_by is not None, 5, "no invitation")
            self.check("the invited bot hears invited", True, b.invited_by)
        except TimeoutError:
            self.check("the invited bot hears invited", False, "nothing within 5 s")
            return
        self.check("accept_invite is sent", client.do(b, "accept_invite").ok)
        try:
            # Members are added one by one: wait until both bots see both.
            client.wait_for(lambda m: all(x.group and len(x.group["members"]) == 2 for x in (a, b)), 5, "no group")
            self.check("both bots see the group", len(a.group["members"]) == 2, str(a.group))
        except TimeoutError:
            self.check("both bots see the group", False, "no group percept within 5 s")
            return

        # `say` with channel "party" reaches the group; the others hear it as a `chat` percept.
        party = client.do(a, "say", text="Group up.", channel="party")
        client.pump(1.5)
        heard = [s for c, s in b.heard if c == "party"]
        self.check("party chat reaches the other bot", party.ok and bool(heard), party.reason or str(heard))

        # `leave_group`: the group percept becomes null.
        self.check("leave_group is sent", client.do(b, "leave_group").ok)
        try:
            client.wait_for(lambda m: b.group is None, 5, "still grouped")
            self.check("a bot that left sees no group", True)
        except TimeoutError:
            self.check("a bot that left sees no group", False, str(b.group))

    # -- rules ----------------------------------------------------------------------------------------------

    def _rules(self, client: Client, a: Bot) -> None:
        self.refused("resurrect while alive is refused not_dead", client.do(a, "resurrect"), "not_dead")
        self.refused("an unknown intent is refused unknown_intent", client.do(a, "dance"), "unknown_intent")
        self.refused("an intent without its fields is refused invalid", client.do(a, "attack"), "invalid")

        # Intents are limited per bot and second (`intents_per_s`, less for a lone bot). Over the limit the
        # answer is `throttled` with `retry_ms`: a program waits that long instead of asking again at once.
        throttled = None
        for _ in range(60):
            result = client.do(a, "face", yaw=0.5, patient=False)
            if result.reason == "throttled":
                throttled = result
                break
        if throttled:
            self.check("asking too fast is refused throttled, with retry_ms", throttled["retry_ms"] > 0,
                       f"retry in {throttled['retry_ms']} ms")
            client.pump(throttled["retry_ms"] / 1000 + 0.5)
        else:
            self.skip("asking too fast is refused throttled", "60 intents went through (a hot bot, or a high limit)")
        tiers = [p[1] for p in a.seen("tier")]
        self.check("the bot's activity is known", a.tier in ("hot", "warm", "parked"),
                   f"{a.tier}; changes seen: {tiers or 'none'}")

    # -- losing the connection -------------------------------------------------------------------------------

    def _reconnect(self, client: Client, a: Bot, b: Bot) -> Client:
        # When a program goes away, its bots stand where they are for the grace period. A new connection
        # attaches them again, without a new login: the program picks up where it was.
        names = [a.character, b.character]
        session = client.session
        client.close()
        time.sleep(1)
        client = Client(self.url, self.token, self.client_name, session=session, log=self.log)
        self.check("signing in again with the earlier session", bool(client.session))
        came, refused = client.attach(names, timeout=20)
        self.check("attach takes over bots still in the world", len(came) == 2, str(refused))
        return client

    # -- leaving ---------------------------------------------------------------------------------------------

    def _leave(self, client: Client) -> None:
        bots = list(client.bots.values())
        if bots:
            # `delete` refuses a bot in the world.
            online = client.request("delete", bots=[bots[0].character])
            r = online.get("results", [{}])[0]
            self.check("deleting a bot in the world is refused online", r.get("reason") == "online", str(r))
            # `detach`: `detaching` at once, then `detached` (reason `asked`) as each leaves.
            answer = client.detach(bots)
            self.check("detach takes the bots out", answer["op"] == "detaching" and not client.bots)
        names = getattr(self, "names", []) + ([self.extra] if getattr(self, "extra", None) else [])
        if names and not self.keep:
            gone = client.request("delete", bots=names)
            self.check("delete removes the tour's bots", all(r.get("ok") for r in gone.get("results", [])),
                       str(gone.get("results")))
        client.close()

    @staticmethod
    def unit_name(a: Bot, guid) -> str:
        return a.units.get(guid, {}).get("name", str(guid))

    def _walk_to(self, client: Client, a: Bot, pos, within: float) -> None:
        # `move_to` goes at most 200 m, in a straight line: a longer way is walked in parts.
        for _ in range(4):
            distance = flat_distance(a.pos, pos)
            if distance <= within:
                return
            part = min(1 - within * 0.8 / distance, 190 / distance)
            moving = client.do(a, "move_to", pos=[h + (t - h) * part for h, t in zip(a.pos, pos)])
            if not moving.ok:
                return
            try:
                client.wait_for(lambda m: any(p[1] == moving["id"] for p in a.seen("arrived") + a.seen("stopped")),
                                moving["eta_ms"] / 1000 + 5, "not there")
            except TimeoutError:
                return
