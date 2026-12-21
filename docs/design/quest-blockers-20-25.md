# Quest blockers at levels 20 to 25: decisions

Drill 20261105T120747-03194d17 (overkill gear, commit 03194d170) left three quests unfinished in
the bot's hands. Two of them need a design decision, and they are written up here with the options.
The third (Redmoon's Reekage, 5576) was a server and bot fault and is fixed on the branch
`fix-20-25-drills`.

## 1. Quests 5078 and 5655: a CompleteEvent names an event of another world

**Evidence.**

* 5078 Breaking and Entering, objective 7425: CompleteEvent 100, "Defend against ICI Snowshadow
  attackers", marker WorldLocation2 29002 (world 51, zone 240). Public event 100 is Bloodfire Arena
  (`public_events.json`), whose WorldLocation2 17144 is in world 22 (Deradune). Its objectives are
  "Kill Air-Dropped Creatures" waves of TargetGroup 2450. No public event objective in the client data
  carries the text "Defend against ICI Snowshadow attackers".
* 5655, objective 8449: CompleteEvent 163, "Ignite 2nd Signal Flare and repel Zombies", marker
  WorldLocation2 18182 (world 51, zone 1251, Raxen's Holdout). Public event 163 is The Iron Sentry
  (Levian Bay, world 1387, "Defeat the Exile Warbot").
* `Zone.PublicEvents.zone_loaded/1` starts only the events of the zone's own world
  (`Definitions.for_world/1`), so neither event can start in world 51 for these quests. The objective
  waits for a run that never comes (the drill's `event_objective` and `objective_stuck` blockers).
* The rule that covers this case exists only for instanced events
  (`ObjectiveRules.unserved?/1`: an instance of another world with a level below its entry level is
  stood in by its marker). An open-world event of another world is never checked against the quest's
  worlds.
* Scope of the mismatch: 28 of the 29 CompleteEvent objectives in the client data that have a defined
  event and a map marker name an event whose world is not a world of their markers. Quests at levels
  20 to 25 among them: 5078 (level 23), 5655 (25), 5724 (25, objectives 8541 and 8542), 4694 (20).
  The other quests range from level 6 to 50.
* Event 401 (Zombie Invasion, Whitevale, world 51) is the event the bot did join during 5078: its
  kill group 6490 resolves to creature 24066, whose captured spawns lie 230 m and more from the event's
  anchor (the event's radius is 300 m). The bot sat in the event for 240 s and killed none (`units []`).
  Recorded here, not decided.

**Decision: how a quest's event that is in another world is completed.**

Option 1 is in place since 2026-12-20 for every event of another world, instanced (GitHub #2020) or not. The numbers are
those of holdouts (PathSoldierEvent rows 100 and 163), so option 2 would look in the wrong table; the fights themselves
are reconstructed quest by quest.

1. **Marker stand-in for every such event.** Extend the existing `unserved?/1` rule to open-world
   events: an event whose world is not one of the quest's worlds is unserved, so the objective's marker
   stands in for it (as for the other designed stand-ins, `designed-values.md`, Quests). Fixes 5078,
   5655, 5724, 4694 and the other 23 objectives in one rule. Our design, not retail evidence. The bot already
   walks to markers, so no bot change is needed. Our lean: this.
2. **Re-link each objective to the event its text describes.** For 5655 the candidate is event 401 (it
   is about zombies in world 51), for 5078 none exists in the table. Retail evidence is missing for
   every link, so each one would be a guess, and 401's objective 1665 needs the 240 s the bot could not
   finish, so the bot would need work too.
3. **Leave the objectives as they are and record them as client data mismatches.** The 28 rows go to
   the extractor's review, and the quests are marked as not completable in drills until the data is
   settled. Honest, but these quests stay blocked for every bot run.

## 2. Quest 5397 (Purging the Truth(bound)): the kill top-up is skipped, so no units stand

**Evidence.**

* Objective 7941 is KillTargetGroups (type 8), `data` 2362 (a CreatureIdGroup of seven creatures),
  `count` 12, dynamic. The bot's "0/1000" is per mille: each kill adds 1000 / 12 and the twelfth
  completes it (`Info.max_progress/1`, `QuestLog.apply_progress/3`). Credit is computed right
  (`test/quest/truthbound_kill_credit_test.exs`).
* Captured or designed spawns of the seven: 22890 and 23051 in world 51 (4,470 m and 1,140 m from the
  marker, outside it); 22807 in world 22 only; 23050, 23052, 23053 and 22809 in no world. The marker is
  WorldLocation2 16347 (world 51, radius 71).
* `tools/designed_spawns/generate.py`, `place_top_ups`, skips a kill objective when any captured
  creature lies in its marker area (`if any(in_marker_area(p, mk) for p in captured_creatures[world])`).
  That area holds 52 captured spawns of other creatures (22456, 22458, ...), so nothing is topped up and
  nothing is written to `unplaced`. The 12 kills have no units to take.
* Separately, the bot's fight with 22807 (Holdout: Moodie Mysticism, world 22) was futile: its spells
  were refused with cast result 0x33 at 2.5 m. The meaning of 0x33 is not in the repository, so this is
  open and not part of the decision below.

**Decision: how the designed spawns cover a kill objective whose marker holds other creatures.**

1. **Narrow the rule.** Top up a kill objective when no captured spawn of its target creatures lies in
   its markers (not when no creature at all does). Regenerate `designed_spawns.json` and review the
   diff; it adds units to every kill objective of this shape, so the change is wide. Our lean if the
   capture's density is not the reason the rule exists.
2. **Hand-place one designed set for objective 7941 only.** Twelve units of the seven creatures on the
   marker ring, with a `basis` naming the objective. Narrow and quick, but a one-off rule outside the
   generator.
3. **Keep the rule and mark the quest as data-limited.** The quest stays unfinishable by a drill until
   a capture of those creatures exists. Accurate, and the least work.

## What is fixed on the branch (no decision needed)

Redmoon's Reekage 5576, objective 8221: SpellSuccess (type 11), Spell4 30832, TargetGroup 2591, a
FactionIdGroup (type 3, faction 390; the Marauders' faction 656 is its child). The server credited a cast
only through creature groups (`Relations.target_groups/1`), so no hit on a Marauder counted. The bot
planned no targets for the group, because `Knowledge.plan/1` used creature groups only, and cast at no
creature. Both are fixed, with `test/quest/faction_group_spell_test.exs`. Only two SpellSuccess objectives
in the client data have a faction group (8221 and 6761, Spell4 30173), and both gain credit.

## 3. Quest 5398 (The Ascendant Champion): the Eldan Teleporter that moves the player into zone 1288

**Evidence** (drill d05, Dominion warrior, overkill gear; objective 8051, the first of 5398).

* Objective 8051 is EnterZone (type 17), `data` 1288 (WorldZone "Truthbound Encampment"), marker
  WorldLocation2 17278 (world 51, zone 1175, at 2430.4, -996.4, 197.0). The text says "Use the Eldan
  Teleporter in the Truthbound Encampment to find ..."; objective 7969 follows it.
* The teleporter is a captured prop, creature 23442 "Q5398 - PE105 - W1318 - Eldan Teleporter (Prop -
  Outside) - Whitevale - Tract 2.5 - BB1", 7.3 m from the marker. It has no activate spell
  (`spell4IdActivate00` 0), so it is a pad, not a button.
* `eldan_teleporters.json` (32 pairs) has no pair for it: no `from` at 17278 or 23442, no `to` in zone
  1288. Its inside end is not in the captured spawns (no Eldan Teleporter is captured in zone 1288).
* The teleporter machinery (`BezgelorWorld.Teleporters`) moves a player only through a pair in that
  file. So stepping onto 23442 changes nothing.
* The bot's plan for EnterZone (`Knowledge.plan/1`, `{:zone, 1288}`) walks to a place in the zone and
  reports the zone change. The client then reports zone 1288 at the marker, and the server, whose zone
  map says 1175 there, ignores it (`BezgelorProtocol.WorldZone.compare/2`, "client reports zone 1288,
  the server has 1175 ... ignored"). The server takes a client report only for a subzone, a parent, or
  a zone with a WorldLocation2 marker standing there (`marker_here?/3`). Zone 1288 has none at that spot.
* The bot never walks onto the prop; the server would have moved it if a pair existed.

**Class.** Primarily a data gap: the Eldan Teleporter pair for this door is not in the data, and the
inside end (where the player lands in zone 1288) is not in the client data either. Secondarily a bot
gap: `{:zone, z}` never uses a teleporter that stands at the zone's marker. Server: correct as it is (the
zone map says 1175, and the report is ignored as designed).

**Decision: where the player lands in zone 1288.**

1. **A designed pair.** Add a teleporter from 23442 (or marker 17278) to a designed arrival inside zone
   1288, at WorldLocation2 31095 "Truthbound Encampment" (2538.2, -999.0, 137.3, radius 153; its own
   zone is 1175, so the arrival is a guess). Teleporter machinery and generator (`tools/teleporters/`)
   unchanged; the bot then steps onto the prop. Provenance `guess`. Our lean.
2. **A marker stand-in.** EnterZone 1288 is complete when the player stands in the area of WorldLocation2
   31095 (no teleport, no pair). Cheapest, but the quest's own "use the teleporter" step is skipped, and
   the zone the server records stays 1175.
3. **Data correction.** The client's zone map says 1288 at the marker (the client's report is 1288
   there). Add the marker to zone 1288 in the server's zone map, so the report is taken as the
   `marker_here?` rule. Changes where the server places players for every quest in zone 1288. Needs
   the zone geometry checked first.

## 4. Quest 5655 (drill d03): "never accepted" is the chain, not the accept

**Evidence.**

* 5655 has no prerequisite (`prerequisiteId` 0, `preq_level` 22), a level 25 requirement the bot met,
  and its giver is Victor Lazarin (creature 24937, spawn at 4001.0, -968.5, 223.0 in world 51, the
  receiver of 5689 and 5707 too). The drill's character was at 4028, -965, 165 at the start.
* The drill's chain was 5530, 5531, 5532, 5689, 5707, 5655. It completed 5530, 5531 and 5532 by 268 s,
  then spent 805 s on 5689 ("Datachrons of the Departed"), and the 1200 s budget ended with 5689 still
  accepted. 5707 and 5655 were never reached. The report had no blocker, since nothing was stuck.
* 5689 is a VirtualCollect (type 32): 15 kills of creatures in TargetGroup 3704 (Mutated Soldier 24745
  and others), with the item 159 dropping. The bot's fights with them were futile (the creatures lost
  ~10 to 20% HP per 20 s; "we 50000000/50000000", many `cast_refused_0xF`). The bot's fight log shows one Soldier killed in the 800 s on 5689 (at 864 s).
* `test/quest/chain_5655_accept_test.exs` shows that the server accepts 5655 for a level 25 Exile
  warrior once 5530 to 5707 are done, from its giver's sight. No gate of its own.

**Class.** Bot (combat speed on the chain's kill grind) and the drill's budget. Not an accept, prereq or
giver problem. The grind's damage is the open question; it shares the futile-fight pattern seen in other
drills (see section 2's 22807). Options: rerun d03 with a larger `--budget` (1800 s or more) to see 5655
accept and fail on CompleteEvent 163 (section 1); or treat the futile fights as a separate combat item.

## 5. Futile fights (drills d03 and d04): the cause, and what is left

**What 0x33 is.** NexusForever `Game.Static/Spell/CastResult.cs`: `CasterVitalCostResource1` = 0x33. The
server's `BezgelorWorld.Spell.Vital.cast_result/2` sends 0x32 + (vital - 5), so 0x33 is the caster lacking
class resource 1 for a spell's cost. For a Warrior that is the Kinetic Energy a spender needs (250 for
Rampage, `2026-10-12-day-one.md`). It says nothing about the target. The bot presses its spenders without
the resource (a known gap: "doesn't use its class's resource rules"), so these refusals are expected. The
note in `explorer-hunts-doors-and-checklists.md` (kill clues on objects are "refused (cast result 0x33)")
and section 2 above read 0x33 as a target refusal. That reading is wrong. The object attacks have no cast
refusal at all: the spells start, go and finish with `hit false` and no damage.

**Futile fights against 22807 and 22890 (d04, Dominion).** Six fights, 16 to 19 casts each, `dealt 0`.
Creature 22807 is "Holdout: Moodie Mysticism", a Soldier Beacon (creationType 10, faction 219 "Friendly To
All"); 22890 is a Gallow Miner flavour NPC (faction 219). Both are members of TargetGroup 2362, a type 9
creature list. A 219 creature is at peace with a player unless it is a kill target (`Faction.at_peace?/3`,
`kill_target?/1`), and `kill_target?/1` built its kill set from `BezgelorData.Paths.target_group_creatures/1`,
which expanded type 1 groups only. Type 9 is a creature list too (`Relations` reads it so, and 51 quest
objectives use one). So neither creature was a kill target, neither could be hit, and the objective's own
kill never counted. The probe before the fix: `kill_target?(22807)` false, `units_hostile?` false for both
an Exile and a Dominion player.

*Class: server bug.* Fixed on `fix-futile-fights`: `Paths.target_group_creatures/1` expands types 1 and 9.
Test: `test/quest/type9_kill_target_test.exs`. Other callers (quest foes, the chain, spell prerequisites,
the explorer and path missions) read the same expansion; the whole `test/quest` suite and the day-one bot
tests are the check for them.

**Left open.** Faction 170 (23051, a Dominion settler depot, an object) is in the same group. A Dominion
player cannot hit it: 170 is the Dominion NPC faction, friendly to a Dominion player. Whether a Truthbound
kill objective should count a settler depot is a data question; see section 2 (the group's members).

**Futile fights against the Mutated Soldiers (d03, Exile).** Mutated Soldier 24745 (faction 379, hostile
to Exile) and Sergeant 61919 are real hostile creatures. The drill's damage ledger shows damage works: 31 of
48 fights ended killed, and Whirlwind alone dealt 251,385. The futile fights are different. At 752 s the
bot was 2.9 m from 24745, and one second later 10.2 m away, with no trace line between them and no
crowd-control or knockback counter in the report (`damage` shows no such spell taken). The server's
position correction for the bot (`position_resyncs` 22 in the drill) is the likely source of the 17 m jump,
but no trace records it. From then on the presses hit false, and the bot's chase did not close the gap for
the 11 s until `futile?` (10 s without a health change) ended the fight. The chase traces stop after ten
walks per fight (`@chase_trace_max`), so the rest of the chase is not on record.

*Class: unresolved between server and bot.* What would decide it: the trace of the ServerPlayerMove or
position resync at 752 s (which packet moved the player, and whether it was a knockback or a correction),
and whether the chase steps moved the bot after it. The drill can answer that without a code change if the
chase trace is not capped for one fight. Options: (a) add a trace of every position resync and the chase's
own steps to the drill, then rerun d03; (b) if the jump is the server's, teach the bot to re-engage a target
it was pushed away from; (c) leave 5655's grind as a known drill cost and rerun with a larger budget.

**Drills to rerun.** d03 (5655) with a larger budget: the Mutated Soldier grind should now be the only
slow part. d04 (5397): 22807 and 22890 should show damage now; the quest itself still needs the spawns of
section 2 (the decision is still open).

## 6. Quest 8817 (The Squirg and I, drill d06, Dominion esper): slow, not stuck

**Premise corrected.** The drill did make progress: the server's quest log read 8 of 10 at the end
(`progress.json`, objective 15823). Nine quest-ability casts were made, and each credited one. The quest
was not complete when the 1200 s budget ended.

**What the objective needs.** Objective 15823 is SpellSuccess (type 11), Spell4 45317 "Squirg Attack"
(effect 17, `targetFlags` 1, max range 30 m), count 10. Its TargetGroup 6464 is a group of groups: creature
24033 "Road Warrior" (faction 171, Exile NPC, Whitevale Tract 3.2) or the members of group 1698 (faction
167, the Exile player faction, which holds no creature). So every credit needs a hit on 24033 (or another
Exile creature). The quest's giver is the Odd Squirg 46520 (faction 373), which the player casts from.

**Where the 1150 s went.** `fight_seconds` 1150 of 1200. Of 22 fights, 18 timed out at 60 s, 4 were
killed. The timeouts are against Victor Lazarin (creature 24937): a level 50 Exile quest giver (faction
171, hostile to a Dominion player) with 99,962,687 HP, who fights back. The bot dealt 11,500 to 15,500 per
60 s fight, which is about 0.01% of his health, so the fights never ended. The futility rule
(`futile?/1`, 10 s with no health change) never fires because his health moves every second.
The quest's casts were interleaved with these fights, so the spell loop got about one cast per two minutes.

**Class.** Bot: the fight target choice (it kept fighting an effectively unkillable NPC) and the futility
rule (absolute health change; it should compare the damage with the target's maximum health). Design or
data: whether a Dominion player should fight Victor Lazarin at all (99.9 M HP at level 50, a quest giver of
Exile's own quest 5706). The server applies the damage as it should (`dealt` and health agree).

**Options.**
1. Bot: count a fight futile when the damage over `@futile_ms` is under 1% of the target's maximum health,
   and never choose a target whose maximum health is over (say) 50 times ours. Our lean, since it holds for
   other unkillable targets too.
2. Data or design: make Exile quest givers hostile to a Dominion player unattackable (a `kill_target?`
   style rule), or make the NPC's health a designed value.
3. Keep the drill as is, and rerun d06 with a larger budget (1800 s or more). It should complete if the
   bot gets about two more casts.

**Accept.** The class run's `accept_refused` is not in this batch (the d06 accept happened at 17 s), so it
is not explained here. Check the class run's own report for its refusal reason.

**Status (branch `bot-futility`).** Option 1 is implemented: the bot's futility window ends a fight
that loses under 1% of the target's maximum health in 10 s (`BezgelorWorld.DayOne.Bot.futile_step/5`).
The attacker rule is implemented too: the bot does not clear an attacker ten or more levels above it
that no objective or kill target names (`outclassed?/2`); its own attacks still land. Option 2 (whether
a Dominion player should fight an Exile giver) is still open. The re-engage after a displacement
(section 5) is not implemented: the cause is not yet on record, so it stays an option.

## 7. Quest 5853 (The Calmwater Ritual, drill 20261105T151429-f28fd9d7 d01, Dominion engineer)

**The objective.** 8895 is TalkToTargetGroup (type 18), `data` 2787, `count` 3, text "Give the $(vitem=28)
to the $m(creature=34846) in Calmwater Commune" (marker WorldLocation2 19605, world 51, zone 1314, radius 25).

**Answers.**
* **Three distinct targets?** No. TargetGroup 2787 (type 9) lists one creature: 25575 "Auroria Graveyard -
  Wheel Barrow" (an object). The text names 34846 "Calmwater Lightningchanter - Whitevale T4 - Flavor",
  which the group does not list. A talk credit needs a group member (`interacted/4`), so only 25575 can
  count, once. *Class: data* (the group and the text disagree; the group's only member is a wheel barrow).
  *Design* decides which is the recipient.
* **Spawns.** 25575 has five captured spawns, all in world 22 (Auroria). In world 51 the generator placed one
  designed unit at the marker (`designed_spawns.json`, `role` talk, `respawn_time_ms` 0). 34846 has no captured
  and no designed spawn. *Class: data.* The cause in the generator is a rule, not an accident:
  `count = 1 if role == 'talk'` and `respawn = 0 if role == 'talk'` (`tools/designed_spawns/generate.py`, lines
  625 to 628 and 826 to 828). A talk objective gets one unit that is used up by the first talk. So the bot's
  "no unused [25575] (1 used)" is correct, and waiting would not help: the unit does not come back.
* **Is the item consumed?** The server credits the talk on the interaction and does not check or take the
  virtual item 28 (a virtual item is not in the bags; `interacted/4` has no item rule). The bot does not
  present the item; it clicks the unit. Nothing shows the item being needed, so the question is open. *Class:
  design.*
* **The 26095 kill.** The per-mille kill is not 5853's. Objective 8856 (KillCreature, type 2, data 26095,
  count 3, dynamic) belongs to quest 5884 (level 28), which this drill never accepted. Its credit works: three
  kills give 333, 666 and 1000 (`test/quest/quest_5853_kill_credit_test.exs`, 2 tests). The "0/1000" in the
  class run is therefore 5884's objective recorded against 5853. *Class: bookkeeping (the class run's report),
  not the server or the bot.* Check the class run's accepted list.
* **The bot.** The three attempts were all made on the one unit. Nothing else in the world is a recipient, so
  the bot has no other target to choose. *Class: none of the bot's, given the data.*

**Options for 8895.**
1. **Data correction.** Add 34846 to 2787 through a small override of the client target group (no mechanism
   exists today: client tables are read as extracted, `BezgelorData.Store`). Place three designed talk units of
   34846 on the marker ring at 19605, each with `respawn_time_ms` 0 and a `basis` naming the objective. Our lean:
   it matches the text, which is the designer's own words.
2. **Generator rule.** Let a talk objective with a `count` above one get one designed unit per count (on the
   marker ring), for the creature its text names, and stop reading the group as the only recipient. Wider:
   every talk objective whose group is short of its count changes.
3. **Leave it as a client data question.** Record 2787 as a client table mismatch for the extractor's review,
   and mark 5853 as not completable in drills until the table (or a newer patch) lists three recipients.

**Drills to rerun.** None until the owner picks an option. The 5884 per-mille kill is creditable; its own
drill would show whether 5884 is completable (it needs 26095 spawns, which the d01 drill saw).
