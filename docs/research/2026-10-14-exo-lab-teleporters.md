# Eldan Teleporters and the Exo-Lab doors (2026-10-14, #383)

Quests 5693 (Into the Lab Below), 5714 (Turn Up the Heat), 5758 (Mitey Infestation), 8804 (The Arboretum) and the
Exo-Lab quests of the other zones send a player "using the Eldan Teleporter" into a lab under the hillside of the
same world. Nothing in the server moved a player through a door: the day-one harness teleported (#342), so a real
player could not get in. This note records what the data says about how retail did it, what we built and what is
still a guess.

## Cause

* The server had no teleporter at all. NexusForever has the entity types (Platform, Simple, ...) but no trigger
  volumes and no pads; its world database holds the *units* the retail captures saw, not the map's pads.
* The pads have no activate spell. Creature2 23442 "Eldan Teleporter (Prop - Outside)", 39007 "Exo-Lab A37 Outside
  Teleporter Pad", 49392 "Mainroom Teleporter Pad - Top to Augmentation" and the "Teleporter - Outside / Inside"
  units have `spell4IdActivate00..03` = 0, no ActionSet and no InstancePortal. The two fluff spells of the doors
  ("Exo-Lab - Teleport Out / In - Fluff Spell", Spell4 29073 / 29569, 45856 "No Root") only play effects (effect
  types 17 Fluff and 11), they are cast by other spells (Datascape and Grimvault teleports, `Proxy` effect 26).
* The text of the quests is "step onto the teleporter" (7708, 8034), "use the teleporter"; the patch notes of 2014
  say "Increased trigger volume size for teleporters". A teleporter was a trigger volume on the server
  (`TriggerVolume2`, a server table that is not in the client data; `triggerVolume2IdRestriction` is in the client's
  strings), not a clicked object.
* The objective of "Enter Exo-Lab 78 using the Eldan Teleporter" is an EnterArea (22) whose `data` (2899) is such a
  trigger volume *inside* the lab, and "Enter Exo-Lab 79" an EnterZone (17) of WorldZone 1263: both are credited
  where the lab is entered, so the door only has to carry the player there.

## What retail did (what the data shows)

* The labs lie under the hillside **in the same world** (Exo-Lab 79: pad at y -1006, lab at y -1197; world 22
  for both). A door is two ends, a pad in the open and a pad inside, 100 to 200 units apart in height.
* The retail captures put the invisible unit "Generic Invisible Creature - Simple" (Creature2 21956; 35 spawns,
  all but one in Deradune) at each Exo-Lab door: 14 units from the Exo-Lab 78 door marker, 17 from Exo-Lab 79's, and
  at the pads inside Exo-Lab A37 (its spawns at the two ends of the main hall are 32 and 29 units from the hall's pads; the captured "Mainroom Teleporter Pad", Creature2 49392, is a pad unit of its own).
  The task nodes ("Invis Unit - Task Node - AI Use", 37590) are the lab's AI points, not doors.
* The client's own data names both ends of a door, in two places:
  * `QuestDirection` / `QuestDirectionEntry`: the entries of a direction, innermost first, say "when you are in
    zone Z, go to WorldLocation2 L". For Exo-Lab 79 (direction 64): the zones inside (1294, 1586, 1293), then the
    pad's own small zone 4322 with L = 18545 (-5038 -1003 -2027), then the hillside with the mound marker 18741.
  * `WorldZone.worldLocation2IdExit`: the exit marker of a zone. Exo-Lab 79 - Entrance (1293) exits at
    20522 (-5026 -1197 -1998, radius 7.5); Exo-Lab 78 (1275) at 20521 (-5379 -1084 -1874, radius 7.6): the pad inside.
  Both are what the client's quest tracker and map use to point a player to the door and to the way out.
* No table names the destination as a teleport, so the pairs are derived, and the radius of a pad, the arrival offset
  and the combat rule are ours (see `docs/design/designed-values.md`, "Travel: Eldan Teleporters").

## The data: `eldan_teleporters.json`

`tools/teleporters/generate.py` writes it from the client tables and the captures. Each pair is two records (in and
out) with `from`, `to` (world, zone, position, rotation), `reverse`, `quests`, `provenance` and `basis`.

| Rule | Evidence | Pairs | Provenance |
|---|---|---|---|
| `quest_direction` | A direction of a teleporter quest (or of a lab zone: Exo-Lab, Exo-Site, or a name with the word Lab) lists a door after the entries of the zone it leads into; that zone's exit marker is the pad inside; each end moves to the captured pad unit within 30 units. A door marker standing on a captured teleporter pad unit is a door whatever the quest names (report 48, below) | 15: Exo-Lab 78, Exo-Lab 79, Exo-Lab A37 (outer door, main augmentation area, information station), Exo-Lab 83 (Galeras), Exo-Lab 71 The Arboretum, the Elder Vault, Engineering Sublevel Theta and Security Hub Sigma (Levian Bay), Sim Core N-12 (Whitevale), the Decontamination and Recontamination Rooms (Grimvault), Primal Kinesis Lab 9 (Wilderrun), the Integral Functions Lab | derived |
| `paired_spawns` | Two captured pad units whose descriptions differ in one word (Outside / Inside ...), one spawn each | 3: the two Malgrave Eldan Teleporters (Exile, Dominion), "Teleporter - Outside / Inside" of Ellevar Q6911 | guess |
| `twin_spawns` | One pad unit captured twice, one above the other | 0 (the Arboretum pair is found by the first rule) | guess |
| `pad_controller` | An EnterZone objective's map marker stands on a captured "Q<quest> - Teleport Pad Controller" unit; the objective's zone's exit marker is the pad inside; both ends are the markers | 3: the Augmentation Chamber (6969), the Nanite Repository (6970) and the Essential Reactor Entrance (6971) of Exo-Site N22, Camp Viridian, Celestion | derived |

Quests served (the `quests` of the records): 5693, 5694, 5695 (Exo-Lab 79; 5714's "Enter Exo-Lab 79" is the same door, its
direction names no lab zone), 5758, 5766 (Exo-Lab 78), 5905, 5907, 5908, 5992, 5993 (A37), 4851 (Exo-Lab 83), 5859, 5959
(Elder Vault), 5859, 5860 (Security Hub Sigma), 5960 (Engineering Sublevel Theta), 6438, 7499, 8804 (The Arboretum),
9745 (Sim Core N-12), 8997, 8998, 9006, 9007 (Grimvault), 7768 (Primal Kinesis Lab 9), 8217, 8218, 8219 (Integral Functions Lab).

The records of the first rule also carry `from_marker` / `to_marker`, the WorldLocation2 ids of the door and of the pad
inside. `Teleporters.beyond/1` uses them for one thing: an EnterArea objective that `Quest.Info` places by its
QuestDirection (#342) at a door ("Enter Exo-Lab 78 using the Eldan Teleporter", objective 8609, direction 2113, whose first
entry is the door marker 18762) is placed at the pad inside (20521) instead: it is done by going *through* the door, not by
standing at it. Only 5758's objective is moved by this; 5693's (Martinus) and the EnterZone ones are inside already.

Left out on purpose: instance maps (Exo-Lab Prime, XC42, Temporal Quarantine: `Instances` owns the way in),
consoles and panels, hops between two zones of a lab that no teleporter quest or pad unit backs.

## The rule in the server

* `BezgelorWorld.Teleporters` (pure): loads the file, `step/3` decides from the pads of a world, a position and the
  player's state whether a pad fires. A pad fires when the player *enters* its sphere (4 units) from outside;
  a player first seen inside a pad (arrival by the other pad, login) does not fire it, and a pad is armed again
  when the player has left it by 2 units more.
* `BezgelorWorld.Zone.TeleporterHooks` (one line in `Zone.Instance`'s `player_moved`): checks the move, and sends the
  player's connection `{:teleport_to, location}` (as a spell's Teleport effect does): the ordinary teleport
  (`BezgelorProtocol.Teleport`: ServerChangeWorld, saved destination, `session.teleported` with kind `teleporter`).
  Within a world the player leaves the zone instance and joins it again, as for any teleport.
* Logging `[Teleporter]` (info on use), telemetry `[:bezgelor, :teleporter, :use]` (`id`, `rule`, `provenance`,
  `world_id`).

## Tests

* `apps/bezgelor_world/test/teleporters_test.exs`: the data (every record has a consistent reverse, valid worlds and
  positions, the five quests' doors are there) and `step/3` (arrival does not fire, entering fires once, the margin,
  height).
* `apps/bezgelor_world/test/e2e/exo_lab_session_test.exs` (headless client, oracle on for every packet but the
  creature flood): a Dominion Warrior accepts "Turn Up the Heat", walks to the Terminite Mound ("Go to the
  Terminite Mound" completes), walks onto the pad, gets ServerChangeWorld, loads and stands on the pad inside Exo-Lab 79;
  reports WorldZone 1293 and "Enter Exo-Lab 79 using the Eldan Teleporter" completes; stands still (no bounce),
  walks off and back onto the pad, and is carried out to the door.
* `apps/bezgelor_world/test/e2e/exo_lab_session_test.exs`, second test: "Mitey Infestation" (5758) is done at the
  pad inside Exo-Lab 78, not at the door marker 14 units from the pad.
* `test/quest/levelling_blockers_test.exs` (updated): objective 8609 is placed at WorldLocation2 20521; the door
  marker no longer completes it.
* `apps/bezgelor_portal/test/.../teleporters_live_test.exs`: the admin page.
* The day-one harness takes the door when the target lies behind one (`Knowledge.door/4`, `Bot.through_door/5`; a pad on
  the way, the target on the floor of its other end, 50 units or more below the pad). Replays, Dominion Mechari Warrior,
  fast mode, oracle off, no teleport to the lab (the harness only teleports to its start at the mound):
  5758 Mitey Infestation (start `22:-5200,-940,-1700:12`): completed in 205 s including the ten kills inside, 1 door;
  5714 Turn Up the Heat then 5693 Into the Lab Below (start `22:-5100,-950,-1800:12`, `DAY_ONE_ONLY_QUESTS=5714,5693`):
  both completed, 5693 9 s after 5714, 4 doors (in to the kills, out to hand in, in to Martinus). Before, the bot
  walked straight through the hillside.

      cd apps/bezgelor_world
      DAY_ONE_FACTION=dominion DAY_ONE_RACE=mechari DAY_ONE_CLASSES=warrior DAY_ONE_MODES=fast DAY_ONE_ORACLE=0 \
        DAY_ONE_START_AT=22:-5100,-950,-1800:12 DAY_ONE_ONLY_QUESTS=5714,5693 DAY_ONE_STOP_AFTER=5714,5693 \
        DAY_ONE_TIME_BUDGET=480 ../../scripts/limited.sh mix test test/e2e/day_one_test.exs --include day_one

## Owner report 45: under the pad, no effect, carried twice (2026-10-20)

The Elder Vault pair in Levian Bay (world 1387, `wl19336-wl20473`): "Using this teleporter puts me under the destination
teleporter, and there's no teleportation effect." The dev log showed each step logged twice, a second (in place) teleport
a millisecond after the first.

* **Under the pad.** Both ends of the pair were the captured pad units, and a pad unit stands at the foot of its pad: the
  markers on the pads (WorldLocation2 19336, 20473) are 3.9 and 4.7 units higher, and the owner stood at y -1326.3, one
  unit above the unit and 3.7 below the pad's top. Every record's `to` end now has an `arrival` on top of the pad (the
  marker where it stands on the pad, else the unit plus 4.66, the median height of a marker above its unit); the trigger
  stays at the unit. Of the 22 records, 15 landed at a unit (the Elder Vault, the Arboretum, A37's hall and inner pad, the
  doors of Exo-Lab 78 and 79 and of the Information Station, the Malgrave and Ellevar pairs); the other 7 land on
  markers as before.
* **No effect.** The pads cast nothing; the client's tables have the Eldan Teleporter's own effects in two fluff spells,
  29073 (out: the pad's green skin and beam, the player held for 1650 ms) and 29569 (in: the re-entry effect), used by
  the client's scripted teleports (43116 teleports 500 ms after its proxy of 29073). The pad now casts 29073 on the
  player, carries it 500 ms later, and 29569 plays on landing, through the zone's spell casts.
* **Carried twice.** The client keeps sending its position until it has the server's ServerMovementControlRemove; those
  moves, from the pad it had left, reached the zone after the arrival (which had disarmed only the arrival pad) and fired
  the pad again. The client acknowledges ServerMovementControl with 0x0635 (its handler 0x14057a630); the connection now
  ignores movement after an in-world teleport until that acknowledgement (5 s at most).
* Test: `apps/bezgelor_world/test/e2e/elder_vault_teleporter_session_test.exs` (headless client, oracle on), and the
  data tests in `teleporters_test.exs`.

## Owner report 48: a quest arrow to a pad that does nothing (2026-10-21)

"An 'f' quest arrow directed me to this telepad and I'm not teleporting", at (-2826.4, -1321.8, -5953.9) in the Elder
Vault (world 1387, zone 2602), on Skeech Incursion (5960). The arrow is the client's QuestDirection 11 of "Kill Skeech"
(objective 9027): in Engineering Sublevel Theta (zone 1346) go to WorldLocation2 20018, in the Elder Vault go to 19932
(-2826.0, -1321.7, -5954.1), the marker on the captured pad unit 26007 "Levian Bay - ACT I - Eldan Teleporter - Surface"
(0.3 sideways, 2.5 below it). The same pad is "the Eldan Teleporter to access Engineering Sublevel Theta" of 5959's
objective 9022.

* **Why it was missing.** The first rule reads a door only from a direction whose objective names a teleporter (9027 is
  "Kill Skeech") and only into a zone whose exit marker has a radius over 1.0 (Theta's 20475 has 1.0). Security Hub Sigma's
  pad on the east side of the vault (20560, directions 3, 4, 5, 7 of 5859 and 5860; zone 1310's exit 20474, radius 1.0) was
  left out the same way.
* **The rule.** A door marker standing on a captured teleporter pad unit (2 units sideways, 8 up or down) is a door; the
  zone named before it leads in through its exit marker whatever its radius. A door the strict reading already pairs keeps
  its pair: Surfskitter Cave's 19336 follows Theta's entries in directions 9 and 10, which list the Elder Vault first (the
  entries are a lookup by zone, not always innermost first), and stays the Elder Vault's door. A door named after two
  zones equally often is left out. Five pairs came in: the two Elder Vault pads, Sim Core N-12's entrance (Creature2 47375
  "Generic Transimulation Core Entrance Teleporter", world 51) and Grimvault's two contamination rooms (54202, world 1061).
  The arrival is the inner zone's exit marker; nothing is captured there. The quests confirm both inner ends: "Use
  the Eldan Teleporter to return to the Elder Vault" is placed at WorldLocation2 19934 for Theta (5959, objective
  9025) and 19323 for Sigma (5859, 15842), the same points as the exit markers 20475 and 20474.
* Test: `teleporters_test.exs` ("the Elder Vault's pads to Engineering Sublevel Theta and Security Hub Sigma").

## Admin

`/admin/teleporters` (permission `server.view_logs`; `Portal.list_teleporters/0`): every pad with its world, where it
fires and where it lands, the rule and provenance, the quests, and the `!teleport coordinates` command that takes a GM
to it; a filter by name, world or quest. Read-only: the pairs are generated data.

## Open questions (for the client test)

* Does stepping on the pad carry you, or does the pad need a click (the data says no activate spell)?
  Is a 4-unit sphere too small or too large? Does the arrival spot look right (on the pad, facing the marker's way)?
* The Bio-Mech Complex of 6878 "Deciphering the Unknown" has no teleporter in the data. Its entrance marker (25080,
  zone 405) is 100 units above the complex's exit marker (25081, zone 1696); the "Strange Panel - Q6878" units at
  (-2952 -757 -2488) and the lift are what a script drove. Open: how a player gets in. (2026-12-02: both markers
  stand on "Ellevar Teleporter" pads captured as objects, Creature2 32630; the rule `enter_zone_pads` pairs them.)
* Exo-Lab A37's inner hops (security level, information station) are named by Q5992/5993 and pad units, but
  Exo-Lab A37 has more floors than the data pairs; the ones paired are the ones backed by a captured pad unit.
* Faction: the two Malgrave pairs are Exile and Dominion pads; both factions' pads fire for anyone.

## Client test checklist (also the client-test issue #386)

Dominion or Exile character, level 12 or more, `!teleport coordinates` (GM) to the spots:

1. **Exo-Lab 79:** `!teleport coordinates -5059 -965 -1929 22` (the Terminite Mound marker); walk to the pad, about
   110 units southwest at (-5040 -1006 -2044) (Professor Ontus and Bungo Zee stand 15 units from it). Step onto it:
   you are carried (loading screen) to (-5026 -1197 -1998), inside Exo-Lab 79's Entrance. "Enter Exo-Lab 79" (5714, 5693)
   completes. Do not move: nothing happens. Walk 10 units away and back onto the spot: you are carried out to the door.
2. **Exo-Lab 78:** the pad at (-5365 -1005 -1801), the lab's pad at (-5379 -1084 -1874). 5758 "Enter Exo-Lab 78".
3. **The Arboretum (8804):** (-211 -942 -3011) in Everstar Grove (world 990) to (-242 -1123 -3012).
4. Note anything that fires too early, too late or not at all, and where the real pad stands against these spots.
