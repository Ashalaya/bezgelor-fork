# Battlegrounds: Walatiki Temple and Halls of the Bloodsworn, 2026-10-12

Wave C. Player-versus-player matches built on the group finder
(`2026-10-11-matching.md`), the instanced maps (`2026-10-11-instances.md`), the
scripting layer (`2026-10-11-scripting.md`) and public events
(`2026-10-11-events-challenges.md`), with the duels' rules for who may hurt whom
(`2026-10-11-duels.md`). **Walatiki Temple** (capture the Moodie Masks, 10v10) is
built end to end, and so is **Halls of the Bloodsworn** (Hold the Line, 10v10, on the
same machinery: see "Halls of the Bloodsworn" below). One finding about the Halls shapes
everything: the client's tables describe the *Reloaded* game (control points that give
victory points, ejector panels, best of three rounds), not the older attack-and-defend
the public record describes.

Every choice that is ours is in `docs/design/designed-values.md`, "Battlegrounds
(Walatiki Temple, Halls of the Bloodsworn)". Sources are labelled **derived** (a client
table or the client's Lua says it), **reference** (the public record) or **guess**.

## Evidence

| Source | What it gave |
|---|---|
| NF `Matching/Match/PvpMatch.cs`, `ContentPvpMapInstance`, `EventBasePvpContentMapScript`, `IContentPvpMapScript` | The PvP match shape: states Initialized (10 s or everyone in) -> Preparation (`preparationTimeMS`) -> InProgress (`matchTimeMS`) -> Finished; the two messages `MatchPvpStateInitial` (on entering) and `MatchPvpStateUpdated`; `MatchPvpFinished`; the map script hooks `OnPvpMatchState` and `OnPvpMatchFinish`; players join the map's public event on the team of their match team (Red = `RedTeam_2` 6, Blue = `BlueTeam_2` 7); the temporary faction `Faction.MatchingTeam1/2` (391/392) set on `MatchEnter`; resurrection type Holocrypt. No battleground scripts, no rewards, no deserter rules, teams assigned at random. |
| Client tables | `MatchingGameMap`/`MatchingGameType`: Walatiki Temple is world 797 (`Map\KevinVortexQuarry`), maps 27, 28, 29 (levels 6-14, 15-29, 30-49), 10 per team, 90 s preparation, 30 min, rules WaveRespawn with a 30 s interval; the rated map 38 is level 50 (match type 5). Halls of the Bloodsworn is world 3449, maps 99, 104 (levels 15-29, 30-49) and 105 (rated), 60 s preparation, 10 min, wave 20 s. `PublicEvent` 217 "Collect Five Moodie Masks" (type Vortex), 366 "Complete the Battleground" (sub event); `PublicEventObjective` 775/776 "Red/Blue Team Moodie Masks Collected" (gather resource, count 5, teams 6/7); `PublicEventObjectiveGatherResource` 6 and 7 (the totem, the neutral mask, the stolen masks and the carrier spells); `PublicEventCustomStat` "Masks Placed", "Masks Stolen"; `PublicEventStatDisplay` flags; `Faction2` 391/392 "Matching Team 1/2" and 599-605 "PVP Team 1-5", `Faction2Relationship` 391 vs 392 and 599 vs 600 Reviled; `LuaEvent` 54-60 `PvP_CTF_*`, 62-63 and 74-75 `PvP_HTL_*`, 85 `PvP_Sabotage_BombCarrier`; `Creature2` 3009 Moodie Mask, 3010/3011 Red/Blue Team Moodie Mask, 10459/10416 Red/Blue Team Moodie Totem; `Spell4` 38404 (the 3 s activation), 39857, 1488, 1490 (carrier spells: "You are carrying an objective in PvP. Sprint and Dash are disabled."); `CurrencyType` 5 Prestige (cap 12000), 7 Glory; `WorldLocation2` rows of worlds 797 and 3449; `UnitProperty2` 48/49 PvP Power/Defense (ratings), 113 Prestige multiplier, 114 PvP XP multiplier. |
| Client Lua | `MatchTracker.lua` (the mask HUD: how each `PvP_CTF_*` event moves the icons; Hold the Line's round tracker), `PublicEventStats.lua` (the scoreboard, its team and participant stats, the Leave button, **`OnPVPMatchFinished` draws the winner banner only on an open scoreboard**), `Death.lua` (a `WaveRespawn` match closes the Death window; Holocrypt button), `PvPKillBoard.lua`, `MatchMaker.lua` (the battleground tab, rated types), `Duel.lua`. |
| Decompiled client | `ServerQuestLuaEvent` 0x359 (the LuaEvent message: 14-bit id, then typed arguments; a string is 1+7/15 bits of length and one byte per character), the PvP matching messages 0x5E5-0x5EE (already in `ServerMatching*`, oracle-tested). |
| Public record (Ten Ton Hammer "10 Walatiki Temple Tips", "10 Halls of the Bloodsworn Tips", 2014; a Reddit FAQ; a 2014 hands-on) | Walatiki: each team starts with a mask in its base; the first team to hold five wins; another mask appears at one of four places around the bridge and bowl when the gates open and then "every couple of minutes"; carriers cannot sprint or dash and walk slower; masks can be stolen at the enemy's mask stand; a telegraph interrupts the pickup; two power-ups (Attack Power +25%, Speed Boost) lie about; the level range starts at 6. Halls (the older game; the client's tables describe the Reloaded one, see below): three phases, each with a left, a centre and a right point; the attackers must take them to move on, the sides by interacting, the centre by standing on it (faster when outnumbering); the team that does it **quickest** wins; defenders slow them. Battlegrounds scale characters to the top of their bracket; PvP Power later affected healing. Not found: rewards, respawn timing, deserter rules. |

## Architecture

```
 queue (MatchMaker window / !matching) -> Matching.Core / Matcher (two faction teams)
        -> proposal -> accepted -> Matching.Manager: instance owned by {:match, id}, no group
        -> Match.ready: {:zone_pvp, key, {:setup, teams ...}} then each player is teleported to its team's start
 Matching.Pvp  (pure; states, clocks, forfeit, deserters, announcement, rewards)
        |  {:zone_pvp, key, {:state, s} | {:time_expired} | {:finish, winner, reason}}
        v
 Zone.PvpHooks (in the zone: teams, temporary faction, hostility flags, stats, kill notices, respawn waves)
        |  ScriptHooks.pvp_state / pvp_finish  ->  Scripts.WalatikiTemple (map script, world 797)
        v                                              Pvp.Mask (pure rules)  ->  actions: spawn, aura, LuaEvent,
 public event 217 (scoreboard: PublicEvent)                                         public event, {:match, :finish, {:pvp, w, r}}
        |  the zone reports the stats to Matching.Manager.pvp_report -> announcement, Prestige and experience
```

* **`Matching.Pvp`** (pure, called by `Matching.Match`): the match's PvP half.
  `init/3`, `setup/1`, `entered/4`, `advance/4`, `finish/5`, `report/4`, `tick/3`,
  `left/5`. Effects are data: `{:zone_pvp, key, msg}`, `{:send, cid, packet}`,
  `{:pvp_reward, ...}`, telemetry. 27 tests (`test/matching/pvp_test.exs`).
* **Matching changes**: `Matcher.try_pvp/4` builds one team per faction (full, or
  short after the fill timeout, trimmed); `Core.create_proposal` records the sides
  so the popup shows allies and enemies; `Core.force_match/5` puts a GM's players on
  teams in turn and takes overrides; `Match.new` gives each member a `team`;
  `Manager` makes a match-owned instance without a group and teleports each team to
  its own start (`Instances.located/2`, `BezgelorData.Instances.start/2`); `Data.available?`
  admits only unrated battlegrounds whose instance data has a `pvp` block.
* **`Zone.PvpHooks`**: the zone state's `:pvp` and each member's `:pvp_team` and
  `:pvp_active`. Hooks in `zone/instance.ex` are one line each (enter, leave, unit
  fields, hit, death, heal, the wave timer, the `{:pvp, msg}` cast, the info call)
  plus `revive/4` (the wake-here body, shared) and two `script_effect/2` clauses.
* **`Pvp.Combat`** (pure) is the spell pipeline's view: `hostile?/2` (opposite teams
  of a running match; used by `Caster.can_damage?`, `AuraEffects.hostile?`),
  `opposed?/2` (no heals or shields across teams, also in the preparation),
  `damage_factor/2` and `heal_factor/2` (PvP Power/Defense).
* **`Pvp.Mask`** (pure) is Walatiki's rules; **`Scripts.WalatikiTemple`** turns its
  events into creatures, auras, LuaEvents, public event progress and the finish.
* **New script actions** (`Script.Actions`): `{:lua_event, who, id, args}`,
  `{:remove_aura, who, spell4_id}`, `{:pvp, :stat | :objective, ...}`, `{:hurt, who,
  amount, source}`, `{:match, :finish, {:pvp, winner, reason}}`.
* **Invented code removed**: `battlegrounds.json` and its `Store` accessors
  (`get_battleground/1`, ...): they described a map 1001 that the client does not have.

## The match

States, from NexusForever's `PvpGameState` and the tables:

| State | Lasts | What happens |
|---|---|---|
| initialized | until everyone is in, at most 10 s (NF) | the zone is set up (`{:setup, ...}`) before anyone is sent in; each entrant gets MatchEntered and `PvpStateInitial` (team, state, elapsed); the map's public event 217 starts |
| preparation | `preparationTimeMS` (90 s) | nobody can hurt anybody; members of opposite teams see each other as enemies (temporary factions); masks are not out |
| in progress | `matchTimeMS` (30 min) | the first neutral mask appears; the respawn wave timer runs; hostility is on |
| finished | the close timer (GameFormula 656, 300 s) | the result is announced after the scoreboard; the dead are revived; rewards are paid |

The end: the script (a team with five masks, or the clock) or the finder (a forfeit)
names the winner (`0` Red, `1` Blue, `:draw`) and the reason. The finder tells the
zone (`{:finish, ...}`), whose script ends the public event; the zone reports the
stats; **then** the finder sends `PvpStateUpdated(finished)`, `MatchPvpFinished` and
`MatchFinished` and pays. This order is the client's: `PublicEventStats.lua` draws
the banner in `OnPVPMatchFinished` only if the scoreboard (opened by
`PublicEventEnd`) is already shown.

**Forfeit, deserters**: a side with nobody left loses at once; one with nobody
inside for 60 s forfeits. Leaving a match under way is desertion: 15 minutes out of
the battleground queue, told with `ServerMatchingPenaltyUpdated`. Logging out is not.
No vote to kick, replacements or surrender (the scoreboard's Surrender button is for
warplots).

**Respawn**: `WaveRespawn` (derived): every `matchingRulesData00` (30 s) all the dead
come back at their team's start with full health (the client closes its Death window
by itself). The respawn teleports within the instance, so the client reloads the map
(ServerChangeWorld, then ClientEnteredWorld), as for any teleport between positions.

## Walatiki Temple

The data (`priv/data/instances/walatiki-temple.json`, with a label per entry): the
two team starts, the two totems, the four neutral mask places, the carrier spells.
Positions are from `WorldLocation2` rows of world 797 (the map is symmetric about
z=127); which row is which is a **guess**.

* **Masks**: each team's totem (Creature2 10459 Red, 10416 Blue) holds the team's
  mask. A neutral mask (3009) appears at one of four places. Activating it picks it up; activating the
  *other* team's totem steals its mask; activating the team's *own* totem with a mask
  places it (+1 for the team; a stolen mask sends the owner's mask home). Five wins.
* **Carrying**: the carrier gets Spell4 39857 (neutral) or 1490/1488 (the Red/Blue
  mask stolen): Sprint and Dash disabled. Dying, leaving or logging out drops the mask
  where the player was (a creature: 3009 neutral, 3010/3011 a stolen mask). A neutral mask goes back
  to a spawn point after 60 s; a dropped stolen mask goes home after 30 s, at once if its owner's
  team activates it; the thief's team can take it up again.
* **The client's HUD** (`MatchTracker.lua`) is driven by LuaEvents 54-60 with the
  arguments the Lua reads (`Pvp.Mask.lua_events/1`, `lua_drop/1`; documented there).
* **The sub event**: 366 "Complete the Battleground" starts with 217; its "Prepare
  for Battle" (1392) shows in the countdown and "Participate in the Smash and Grab"
  (1383, the client's text) once the gates open, as the Slaughterdome's sub events do.
* **Scoreboard**: public event 217 (objectives 775 and 776, five each); per player
  damage, kills, deaths, healing, damage and healing received, assists, kill streak,
  Masks Placed and Masks Stolen (the table's custom stats).
* **Rewards**: Prestige (100 win / 60 draw / 40 loss, +2 per kill, +1 per assist, +10 per mask),
  experience and credits as a quest of difficulty 4 (win) or 3. Designed; the tables
  give no figures.
* **PvP Power and Defense**: `Pvp.Rules.power_factor/3` (designed).

## Halls of the Bloodsworn

World 3449 (`Map\BattlegroundHallsoftheBloodsworn`), matching maps 99/104/105 (levels
15-29, 30-49 and the rated level 50), 10 per side, 60 s preparation, 10 minutes, wave
respawn every 20 s. Built: `Pvp.Hold` (pure rules), `Scripts.HallsOfTheBloodsworn` (the
map script), `priv/data/instances/halls-of-the-bloodsworn.json`, public events 877 and
876 (`public_event_pvp.json`).

### Which game: what the client says

The first research recorded the public record's version (three phases of three
points, the attackers take them, the quickest wins). The client's tables and texts
describe another game, which is the one built (the older one is issue #143):

| Source | What it says |
|---|---|
| MatchingGameMap 99/104/105 text 742596 | "(10v10) Hold the Line: Occupy the Control Points to gain Victory Points. Activate the Ejector Panels to blast your enemies off the Control Point and gain a burst of Victory Points. The first team to win two rounds wins the match!" The name is "Halls of the Bloodsworn: Reloaded" |
| PublicEvent 877 (type Hold the Line, teams 6 and 7) | objective 5161 "Capture Control Points" (timed win, 3 000 000 ms, text 742164: "The team with more people on the Control Point owns it. Each Control Point owned generates Victory Points!"); 5162-5164 Center, East, West Control Point (script objectives); 5170 and 5171 Red and Blue Team Points (**victory pool, 1000**); 5172 Round |
| PublicEvent 876 (sub event, parent 877) | 5157 "Prepare for Battle" (60 000 ms), 5158 "Fight for control!"; 5159 and 5175 "Prepare for Battle" (count 30 000, failure 20 000), 5160 and 5176 "Fight for control!"; 5173, 5174, 5203 "Rounds 1, 2, 3" (**capture point objectives, count 100**) |
| PublicEventCustomStat (type Hold the Line) | "Secondary Control Points Captured" |
| Creature2 | 73161 "Control Point" (activate text "Activating Objective 1", no spell: captured by standing on it), 73162 "Ejector Panel" (Spell4 38404, 3 s, range 5, "Activating Ejector Panel"); Spell4Base 59275/59276 "Ejector": 84055 (1 s cast, area) proxies 84056, a ForcedMove away from the caster by 30 m over 1 s |
| Text table | 744598/9 "The Red/Blue Team has won the round!"; 744600-2 "The Central/East/West Ejector Panel has initialized!"; 750611-13 and 750619-21 "The Red/Blue Team has activated the Central/East/West Ejector Panel!" |
| MatchTracker.lua | `ktHTLTeamInfo`: the two **progress bars** read the count of 5170 (Red) and 5171 (Blue); the round tracker reads `GetOwningTeam()` of 5173, 5174, 5203 of the sub event (6 Red, 7 Blue; `MatchPoint` lights when a team has two); `PVP_BG_HALLS_ROUND_WINNER` calls `UpdateHTLRound`, which re-reads those objectives; `PvP_HTL_PrepPhase` resets the capture modifier and redraws; `PvP_HTL_Respawn` shows a hint arrow nothing sets; `PvP_HTL_TimeToBeat` is registered but its handler does not exist |
| Old strings in the text table | 98884 "Welcome to the Hold the Line game type. The blue team must capture 3 control points while the red team must defend for 10 minutes." and 98803/98851 "Control Point 1/2 has been captured": the earlier attack-and-defend, deprecated |

The retail numbers (the rate of victory points, the radius of a point, the ejector's
burst and cooldown, where everything stands) are not in the tables; ours are in the
designed values (`Pvp.Rules.hold/0`, "Halls of the Bloodsworn: Hold the Line").

### The game as built

```
 Pvp.Hold (pure): phases idle -> fight(1) -> round_over -> prep -> fight(2) -> ... -> over
   tick(presence, now):  who has more living players on each point owns it (a tie changes nothing)
                         every owned point gives point_rate victory points a second
                         a pool of 1000 wins the round
   fire_panel(point, team, enemies): a burst of points for each enemy, the panel cools down
   expire():             more rounds, then more points, else a draw
 Scripts.HallsOfTheBloodsworn (map script, one second timer) turns the events into actions:
   spawn control points and panels; start events 877 + 876 (preparation); the points are set in
   objectives 5170/5171; the winner of a round is the owner of 5173/5174/5203; LuaEvents 75 and 106;
   system chat; {:pvp, :truce, on?}; {:pvp, :start, team, ...} + {:pvp, :regroup} to swap the ends;
   {:push, player, position} for the ejector; {:match, :finish, {:pvp, winner, :completed}}
```

* **A match**: the group finder's preparation (60 s), then round 1 begins (the objective
  "Prepare for Battle" 5157 ends, "Fight for control!" 5158 starts, `PrepPhase(false)`).
  A round is won by 1000 victory points. The winner is announced (objective owner, LuaEvent 106,
  a chat line) and a **truce** begins (nobody can be hurt; `PvpHooks.set_truce/2`): 10 s. Then
  the **sides swap**: the script moves each team's start (`PvpHooks.set_start/3`) and everybody is
  sent to the new one (`regroup/2`: the dead come back at full health, the living are teleported
  within the instance, so the client reloads the map as for a respawn wave), `PrepPhase(true)`, the
  next "Prepare for Battle" objective (20 s). Then the next round. The first team with two rounds
  wins; the 10 minute limit of the game type covers all of it, and at the limit the rounds, then
  the points, decide.
* **Ownership** is the number of living players of each team within 10 units of the point,
  counted once a second; the team with strictly more owns it (the old owner keeps it on a tie).
  Every player present when a team captures gets the scoreboard stat.
* **Ejector panels**: a player activates a panel (the same client cast and `on_activate` hook as
  the masks); enemies within the point's radius are put just outside it (`{:push, ...}`, the
  SetPosition a ForcedMove sends; no world change), the team gets a burst. The panels announce
  themselves when ready.
* **Engine additions** (each pure, or one line in the zone): `PublicEvent.set_count/4` and
  `set_owner/4` (script ops `{:public_event, :set | :owner, ...}`: the victory points are set, not
  added, and restart every round; a capture point objective sends its owner as status data type 2),
  the script actions `{:pvp, :truce | :start | :regroup}` and `{:push, ...}`, `PvpHooks` truce / start
  override / regroup, a `:forced_move` script effect.
* **Admin**: `/admin/matching` lists a Halls match like a Walatiki one; its line shows
  "Red points 340/1000", "Blue points 120/1000" and the rounds won ("round 1: Red"). Close match and
  Force match work as before (`!matching force 99 fast <name>`).

## Differences from NexusForever

NexusForever built the infrastructure and thought of the rest as scripts to come. We
keep its states, messages and temporary factions. We differ, in the open: the result
waits for the scoreboard (the client's order); the clock names a winner by score (NF:
always a draw); the teams are the factions, not random; a side that leaves forfeits; a
deserter penalty; rewards; mask rules and data (NF has none); the wave respawn the
table asks for (NF returns Holocrypt for PvP maps and builds none of it); the match
owns its instance and no group is made (NF forms groups per team).

## Packets (all oracle-tested)

`apps/bezgelor_protocol/test/client_oracle/pvp_packets_test.exs`: **ServerQuestLuaEvent
0x359** (new: id 14 bits, count, typed arguments; our string is one byte per
character, NF writes UTF-16: the oracle rejected NF's width), PvpStateInitial 0x5E8,
PvpStateUpdated 0x5EA, PvpFinished 0x5E9, the kill notice 0x5E7, the inactivity alert
0x5E6, ServerEntityFaction 0x934 with 391 and 392, the penalty list 0x5D9. For the Halls:
LuaEvent 75 (`PvP_HTL_PrepPhase`, a bool) and 106 (`PVP_BG_HALLS_ROUND_WINNER`, two ints) in
`pvp_packets_test.exs`, and the public event objective update / status update with capture point data
(status data type 2, a team) in `public_event_packets_test.exs`. The system chat line is the existing,
oracle-tested ServerChat.
`matching_packets_test.exs` has the rest of the family. Not sent: the pool update
(arenas), team info (names), ratings, `ClientPvpToggleFlags`.

## Admin surface

`/admin/matching` ("Group Finder"): a battleground match shows its state and the time
left in it, the winner and reason once over, each member's team (Red/Blue badge),
and the live numbers from its zone (masks placed per team, kills, deaths). Close match
works for it (audited `matching.close_match`); **Force match** takes any online
characters and puts them on opposite teams for a battleground. Tests:
`matching_live_test.exs` (3 new). No player view (the client's scoreboard is that).

GM chat: `!matching force <mapId> [fast] [name ...]` (see below).

## Events and logging

Stream types (Taxonomy, catalogue in `2026-10-11-event-stream.md`): `pvp.state`,
`pvp.finished`, `pvp.kill`, `pvp.objective` (mask picked up, stolen, dropped, placed),
`pvp.reward`, `pvp.deserter`. Halls adds objective kinds `point_captured`, `ejector`, `round_started`
and `round_won` (the last two without a player; `score` is the round or the burst). Telemetry `[:bezgelor, :pvp, ...]`
(`docs/observability.md`). Logs carry `[Pvp]` (zone) and `[Matching]` (finder).

## Tests

* `test/pvp/mask_test.exs` (20): the mask rules, timers, scoring, drops, LuaEvent arguments.
* `test/pvp/rules_test.exs` (14): teams, the table values, availability, rewards, PvP Power and Defense, who may hurt whom.
* `test/matching/pvp_test.exs` (27): queue (full, short, trimmed, below minimum, real random queue and brackets), the match's states and clocks, the end and the report, rewards, deserters, forfeits (explicit and by disconnect), refusals, GM matches.
* `test/pvp/walatiki_zone_test.exs` (20, a real zone, every packet oracle-checked): joining, the public event, totems, masks picked up, carried, stolen, dropped, placed, the aura, LuaEvents, win, time limit, the end, kills and stats, the wave, revival at the end.
* `test/e2e/battleground_session_test.exs` (2, two headless clients, oracle on): a GM 1v1 `!matching force`, teams, preparation and match states, five captures, scoreboard before result, Prestige paid, Leave and close; and a fight: no damage in the preparation, damage in the match, a kill with its notice and stats, the wave and the reload.
* `pvp_packets_test.exs` (protocol, 12) and `matching_live_test.exs` (portal, 4 new).
* Halls of the Bloodsworn: `test/pvp/hold_test.exs` (28: the pure rules: ownership by majority and
  ties, victory points and their carry-over, rounds, sides, tie-breaks, the match won 2-0 and 2-1, the
  panels and their cooldown, the clock running out); `test/pvp/halls_zone_test.exs` (16, a real zone with
  fast rules, every packet oracle-checked: the hall's objects, the public events and the prepare phase,
  points held and counted, capture credit, the dead not counting, a round's winner as the owner of its
  objective plus LuaEvent 106 plus chat, the truce, the swap with both teleports, the wave at the new
  start, the match won, ejector panels, the time limit); `test/e2e/halls_session_test.exs` (1, two
  headless clients, oracle on: a GM `!matching force 99` 1v1, preparation and match states, events 877
  and 876, round 1 for Red, both clients told, the swap with both reloading the map and the starts
  exchanged, round 2 for Red, scoreboard before result, Prestige 120 and 40, Leave and close);
  `public_event_test.exs` (5 new: the templates, `set_count`, `set_owner`, the packet, the preparation
  timer); `rules_test.exs` (2 new: Halls available, instance data valid).

## Open questions (need the client)

1. **Hostility display**: do the temporary factions 391/392 make the other team red
   and attackable with hostile abilities? (It is what NF does and what the faction table implies.)
2. **Team start, totems, mask places** are guesses from unlabelled `WorldLocation2` rows. Where do
   players actually appear; are the totems at the bases; do the masks show in the right bowls?
3. **The timer label**: `PvpStateInitial/Updated` carry `TimeElapsed`; we send the time since the
   state began. Does the HUD's countdown (preparation, then match) read right, or is it reversed (as NF's code suggests)?
4. **Mask HUD**: do the icons follow each event (pick up, steal, drop, recover, place)? The argument
   mapping is read from the Lua, which is inconsistent between events (see `Pvp.Mask.lua_events/1`).
5. **The scoreboard** (`Tab`/`U`?): columns, team names (no `ServerMatchingPvpTeamInfoUpdate` is sent), the
   Leave button, the winner banner after the match.
6. **The respawn reload**: the wave teleports within the instance, so the client reloads the map. Is a
   loading screen on every respawn acceptable (retail had none)? A smoother way (a position set without
   a world change) is a follow-up.
7. **Carrier movement**: the spell disables Sprint and Dash; the public record also says slower.
8. **Rewards** (Prestige amounts) and whether the currency shows (cap 12000).
9. Level 50 players cannot queue (only rated maps exist at 50).

Halls of the Bloodsworn (the checklist below has the steps):

10. **Where everything stands.** The starts (the two ends of the hall), the Center/East/West Control Points,
    their radius and the ejector panels are guesses from unlabelled `WorldLocation2` rows. Is there floor
    under each, are the teams at the ends, do the points look like points? (#144)
11. **The tracker**: do the two progress bars fill from Red/Blue Team Points, do the round dots light for
    the winner of each round (the owner of 5173, 5174, 5203), does `MatchPoint` light for a team with two?
12. **Sides and the map reload.** After a round the sides swap; everybody is teleported within the
    instance (a loading screen). Is that acceptable, and is "swap each round" what retail did?
13. **Rates.** 3 points a second per point, 20 per enemy ejected, a panel ready at 30 s and again 60 s
    after each use: do rounds last 2-4 minutes and does the best of three fit the 10 minutes?
14. **Ejector blast**: enemies on the point are put 14 units from its centre (a SetPosition, no knockback
    animation). Does it look acceptable, can a player be placed inside a wall? (#145)
15. **Chat lines and `PrepPhase`**: are "The Red Team has won the round!" and the panel lines wanted in
    the system channel; does the HUD react to `PrepPhase`?
16. **The Reloaded game itself.** Is this the version players of the final client played (the tables
    say so)? The older attack and defend is #143.
17. **One hall or three segments?** World 3449's `WorldLocation2` rows 51426-51431 are three facing
    pairs stepping down the hall: 51426 (z 1305, facing 0) and 51427 (z 1024, facing 180); 51428 (z
    1041) and 51429 (z 830); 51430 (z 835) and 51431 (z 600). We use only the outer two (51426 and
    51431) as the starts of a single hall. Three pairs fit three segments, one per round, as the older
    game's three phases did; a contributed world database (michaeln23) places the Halls entrances on
    these pairs. Which segment does each round use, and do both teams start inside it?

## Not built: Daggerstone Pass and Riot in the Void (build notes)

* **Daggerstone Pass** (world 2166, "Sabotage", Drop 2, 2014): matching maps 20, 23, 43 and 44
  (`MatchingGameMap`). PublicEvent 438 "Destroy the Enemy's Fusion Core" with objectives 1415-1417
  "Activate Uplink 1-3" and 1710 / 1711 "Destroy the Red / Blue Team Fusion Core" (anchors
  `WorldLocation2` 38490 at z -337 and 38489 at z -1040, radius 15); the sub event 466 "Complete the
  Battleground" (2002 "Prepare for Battle", 2003 "Participate in Sabotage"), the same shape as
  Walatiki's 366; LuaEvent 85 `PvP_Sabotage_BombCarrier`. `WorldLocation2` 38485 (z -394, facing 0)
  and 38486 (z -983, facing 180) lie 57 m from the two cores, facing opposite ways: the team starts
  (a guess; a contributed world database puts its entrances there). The
  bombs and the uplinks' units are still to be found in the tables. Buildable from the client's data
  in the shape of `Scripts.WalatikiTemple` and `Pvp.Mask`.
* **Riot in the Void** (world 1437, the Astrovoid adventure): PublicEvent 179 is the parent of the
  sub events 403-417 ("Arms Race", "The Sky Is Falling", ... "This Guy's a Riot!") and 495-496;
  `PublicEventVote` 42, 43 and 44 ("Secure the Astrovoid", three choices each, 45 s) pick which
  problems the group tackles; matching map 58 (level 15). Buildable in the shape of the other
  adventures' vote-driven chains (`Scripts.AdventureChain`); a new build, not a data fix.

## Leftovers (GitHub issues)

* #122 Halls of the Bloodsworn (Hold the Line): built (this document); its leftovers are the issues listed under "Halls leftovers".
* #123 Rated battlegrounds, PvP ratings, level 50 play (the unrated brackets stop at 49).
* #124 Walatiki details: interrupts, power-ups, carrier speed, gates, bracket scaling, respawn without a map reload, AFK removal, team names, pets, visuals, positions.
* #125 PvP progression: achievements (types 61, 87, 88, 96), Prestige use, match history, PvP multipliers.
* #126 Values to confirm: rewards, PvP Power/Defense, deserter, timers, `TimeElapsed`.
* #117 (matching follow-ups): its PvP-messages item is done for battlegrounds (state, result, kill notice, penalty); the pool, rating, team info and inactivity messages still wait for arenas, ratings and AFK removal.

* Halls leftovers: #143 the older attack-and-defend rules as a mode; #144 real positions, gates and
  visuals; #145 the ejector with the real ForcedMove and the tracker events not sent; rated Halls at
  level 50 is #123, the values to confirm are #126.

## Client test checklist

Needs two clients (two accounts, both Exile Warriors work: a GM match puts them on opposite
teams). Dev server with GM commands on. (1) is one client alone for the queue window.

**A. The queue window (1)**

1. `!character level 10`. Open the Group Finder (`H`), PvP tab, Battlegrounds. Expected: Walatiki Temple
   listed (and, for the levels it admits, Halls of the Bloodsworn; the rated entries refused when queued). Queue. Expected: the queue window; nothing
   else happens alone (a battleground needs both factions). Leave the queue.
2. `!matching maps 0`: Walatiki Temple (27, 28, 29) "available", Halls of the Bloodsworn (99, 104) "available", the rated ones (38, 105) "not available".

**B. A GM match (2 clients)**

3. Both: `!character level 10`, stand anywhere in Northern Wilds. Client 1: `!matching force 27 fast <name of 2>`.
   Expected for both: a loading screen into Walatiki Temple; the PvP HUD (match tracker) with a 10 s
   preparation countdown; **client 1 is Red, client 2 is Blue** (the tracker's colours); the two stand at
   opposite bases.
4. During the preparation: target each other and attack. Expected: no damage. Check the other player's name
   plate and cursor: **enemy**.
5. The match begins: the tracker shows a neutral mask icon. Walk to the middle (four bowls around the centre) and
   click the **Moodie Mask** (3 s cast). Expected: the carrier buff "You are carrying an objective in PvP.
   Sprint and Dash are disabled." (try sprinting), the tracker's neutral icon goes to your team.
6. Carry it to **your** totem and click it. Expected: the buff goes, "Red/Blue Team Moodie Masks Collected 1/5"
   on the event tracker, the tracker icon clears. The next neutral mask comes about 2 minutes later.
7. Go to the **other** team's totem and click it (3 s, "Detaching Moodie Mask"). Expected: you carry their mask
   (stolen buff), their tracker icon changes; carry it home and click your totem: +1 for you.
8. Steal, then let the other client kill you (or `!character ...` the carrier dead): the mask drops where you
   died; your side can click it to send it home; the other side can pick it up again. Leave it alone for
   30 s: it goes home.
9. Fight: attack each other. Expected: damage, a **kill notice** in the PvP kill board, the dead player has no
   Death window and comes back at its base with the next wave (every 10 s with `fast`, 30 s otherwise), loading
   screen on the way (open question 6).
10. Score five (steal and place five times). Expected: the scoreboard opens by itself, then
    the Victory/Defeat banner; Prestige (currency) goes up (winner 100 + 10 per mask, loser 40); the match
    window's Leave button works.
11. The scoreboard (key as for public events): per player damage, kills, deaths, healed, Masks Placed/Stolen.
12. Leave mid-match with the Leave button: you are out and cannot queue for 15 minutes (the penalty shows in the
    group finder).
13. Time limit: run `!matching force 27 fast ...` with the config `:pvp_match_ms` short (or wait 10 minutes): the
    team with more masks wins; level is a draw.

**C. Portal**

14. `/admin/matching`: the match with Red/Blue badges, the state and the time left, masks 2/5 - 1/5, kills; Close
    match sends everyone out; Force match with two online characters starts a battleground.

**D. Halls of the Bloodsworn (2 clients)**

15. `!character level 20` on both. Client 1: `!matching force 99 fast <name of 2>`. Expected for both: a
    loading screen into the Halls; the PvP HUD with a 10 s preparation countdown; **client 1 is Red, client 2
    Blue**; Red at one end of the hall (north, z about 1305), Blue at the other. "Prepare for Battle" shows in the
    event tracker; the match tracker shows two progress bars (Red/Blue Team Points) and three round dots.
16. During the preparation attack each other: no damage. Walk to the middle of the hall: three **Control Point**
    creatures (Center, East 79 units east, West 79 west) and an **Ejector Panel** next to each. If any stands in
    the void or in a wall, note the place: the data is `priv/data/instances/halls-of-the-bloodsworn.json`
    (`!teleport coordinates -1136.4 -905.0 952.5` is the centre).
17. The match begins ("Fight for control!"). Stand alone on the Center point. Expected: after a second your team's
    bar starts to fill (3 points a second, 1000 to win); the other team's bar does not move. With the second player
    on the same point a tie changes nothing; with more players of one team on it the ownership changes and
    the other team's bar fills instead. The scoreboard (key as for public events) shows
    "Secondary Control Points Captured" 1.
18. Stand on a point as Red while Blue stands on it too and Red uses the **Ejector Panel** (3 s cast): Blue is put
    just outside the point, Red's bar jumps by 20 per enemy, a system chat line says "The Red Team has activated
    the Central Ejector Panel!". The panel is unusable for 60 s; "The ... Ejector Panel has initialized!" appears
    when it is ready (30 s into a round the first time).
19. Hold two or three points until Red reaches 1000. Expected: a system line "The Red Team has won the round!", the
    first round dot lights red, nobody can be hurt for 10 s, then **both players get a loading screen and appear
    at the other end** (Red now south), the bars are empty, "Prepare for Battle" for 20 s, then round 2.
20. Let Blue win round 2: the second dot lights blue; round 3 starts at the first sides. The team with two
    rounds wins: the scoreboard opens, then Victory/Defeat; Prestige goes up (win 100 + 10 per capture, loss 40).
21. Die in round 2 (the other client attacks): the wave (every 10 s with `fast`) brings you back at your **new**
    start.
22. Time limit: let the 10 minutes pass (or shorten `:pvp_match_ms`): the team with more rounds wins, then
    more points.
23. `/admin/matching`: the Halls match with Red/Blue badges, "Red points x/1000", "round 1: Red" once won.
24. The group finder (`H`, PvP, Battlegrounds) lists Halls of the Bloodsworn (levels 15-29 and 30-49) as
    available; the rated one is refused.
