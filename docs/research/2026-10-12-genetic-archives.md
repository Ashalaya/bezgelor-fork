# Genetic Archives to Level 3 (2026-10-12)

Wave E's flagship raid (master plan section 11): the Genetic Archives (world
1462, 20 players) **playable** (Level 1) for the whole raid, **faithful**
(Level 2) for the six bosses, and **tuned** (Level 3) with the encounter
simulator scaled to a 20-bot raid. The research behind every number is
`docs/raids/genetic-archives.md` (labels derived / reference / guess); its
"Build status" section lists what was built from it. Every value chosen here
is in `docs/design/designed-values.md` ("Genetic Archives (raid, Levels 1-3)",
"Encounter simulator").

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (panel 59199 in Western Grimvault, `!instance enter 1462`), start, exit portal 54969, weekly raid lockout (bosses and minibosses), event 159 | 1 | The start (WL 24083) and the Act 2 arrival (WL 36754) are guesses from the anchors |
| Trash (28 kits, 12 packs) and event rooms (5) | 1 | No capture of the raid exists: places are guesses between the anchors |
| Minibosses (10) | 1 (2 for interrupt windows) | Kits and phases as data; their bespoke mechanics (squirgs that buff, Gravity Flux landing zones, the Guardians' banish room) are not built |
| Experiment X-89 | 3 | The platforms' real positions (map props) |
| Kuralak the Defiler | 3 | The lasers' rotation; outer pillar positions |
| Phagetech Prototypes | 3 (L2 gap: the phase realm) | The Augmentor's phase realm (ChangePhase, world phasing); no headless-client test |
| Phage Maw | 3 (L2 gap: the throw, harpoons) | The action-bar throw and the harpoon terminals; no headless-client test |
| Phageborn Convergence | 3 | Tuned with the 20-bot raid (#331): its four bosses at 2,500,000 each, killed in 6:13 with no deaths once the bots stepped out of the Leader's channelled cones; the Bio-Phage Cannon, the role auras |
| Dreadphage Ohmna | 2 | The simulated raid did not kill her (52 % left at 9 minutes: its damage dealers don't reach the leeches 85 m out, every core drained); platform tiles, goo, Corner Prey |

Level 3 here: tuned with the 20-bot raid, killed within its enrage, with
timings checked against RaidCore's; the headless-client test (oracle-sampled)
covers X-89 and Kuralak.

## What was built

### The raid (`BezgelorWorld.Scripts.GeneticArchives`, map 1462)

* Public event 159 "From Archives into Armies" for every player of the
  instance; the sequence is Act 1's Fetid Miscreation (2433), the four
  Malfunctioning minibosses (2388-2391, the Ohmna seal), Dreadphage Ohmna
  (415); every other boss, miniboss, event room and challenge is a bonus
  objective (`public_event_dungeons.json`).
* The Fetid Miscreation's death brings the Genetic Archives Teleporter Unit
  (59792); stepping onto it moves a player to the Act 2 hub.
* Ohmna is sealed (invulnerable, passive) until the four Malfunctioning
  minibosses are dead.
* Challenges are held by the script and advanced when their boss dies:
  Immortal (2572-2577), Skywalker (2702), Deadly Dance Revolution (2498), Clear
  The Air (2499, 2615), Event Horizon (2500), Production Halted (2604),
  Preemptive Strike (2501), Power Conservation (2502), Merely the Prototype!
  (2605).
* Ohmna's death completes the event, spawns the exit portal (54969) and emits
  `instance.completed` per player.
* The weekly lockout (Wednesday reset) is the instance manager's: every
  encounter of `genetic-archives.json` saves on its kill, the ten minibosses
  included ("any boss or miniboss kill saves you"); the Prototypes save when
  their four bots die (`defeated_by`).

### The bosses (encounter modules, `script.module` in the JSON)

| Boss | Module | Mechanics built |
|---|---|---|
| Experiment X-89 | `GeneticArchives.ExperimentX89` | a 61-platform hexagonal floor (one platform = Superheated Vapor Dispersion's footprint, derived); Shattering Shockwave takes the farthest platform of its line, Corruption Globule the one under its target, Strain Bomb (every 4th on the tank) those within 30 m of its carrier; falling; Mighty Leap; Resounding Shout, the bridge, Repugnant Spew, the platform AE; Skywalker |
| Kuralak the Defiler | `GeneticArchives.Kuralak`, `.PulsatingCocoon` | ten pillars; Tainted Ventilation from the inner pillars; Vanish into Darkness twice in phase 1 (hidden behind an outer pillar, Swirling Corruption, interrupt armor 1, an interrupt brings her back with a Moment of Opportunity); phase 2 at 70 %: the outer pillars overload, Outbreak, Chromosome Corruption, DNA Siphon (interruptible only during its channel), Cultivate Corruption 1-2-4-8 eggs with cocoons to interrupt and the 16-egg enrage; Vileness |
| Phagetech Prototypes | `GeneticArchives.PhagetechPrototypes`, `.Bot`, `.CatalystNode`, `.DestructoConstruct` | four bots, two active (Commander at the pull, Augmentor at 20 s, one swap every 60 s with Powering Down / Up); openers (Malicious Uplink, Gravitational Singularity with Event Horizon, ten Catalyst Nodes that need a player each); kits (Destruction Protocol, Forced Production, Borer, Repairbot, Pulse-A-Tron, Destructobots); the 585 s berserk; a bot shuts down at 3 % and the four die together |
| Phage Maw | `GeneticArchives.PhageMaw`, `.PlasmaStorageTank`, `.PlasmaShieldGenerator` | the shielded pull (18 batteries walked into 3 generators); landing; ground phase (Laser Blast, Plasma Flower, Obliterate, Detonation Bomb waves at 20/49/78 s, the rest detonating at 104 s); air phase (Aerial Bombardment, rockets); Crater survived inside the Augmentation Candidate's shield; Clear The Air |
| Phageborn Convergence | `GeneticArchives.PhagebornConvergence`, `.ConvergenceMember` | the god unit runs a weekly roster of 4 of 5; role kits; midphases at 87 s then every 60 s (teleport to the centre, MegaCast with interrupt armor 20 / 10, pods, incubators, Vratorg's damage check; the others invulnerable); Moments of Opportunity on success, raid damage and Preemptive Strike lost on failure; Equalize; after two deaths Impending Demise (twelve closing rings) and Proximity Mines |
| Dreadphage Ohmna | `GeneticArchives.DreadphageOhmna`, `.OhmnaTentacle`, `.RavenousMaw` | the rotation (Body Slam x3, Torrent, Erupt, Devour with 4 interrupt armor, the "bored" tank swap); four power cores drained by leeches (the event's meters 2157-2160; a drained core empowers her and fails Power Conservation); two submerges with Genetic Mutations she eats; tentacles from 50 %; three Ravenous Maws at 17 %; the final phase at 8 % |

### Engine and tooling (additive)

* `BezgelorData.Instances.encounter_creatures/1`: an encounter's `defeated_by`
  units also save it (a council or bots that die together).
* `Script.EncounterSpec.load_instance_encounters/0`: an instance's `units`
  (scripted parts of an encounter: the Convergence's bosses, the Prototypes'
  bots, event-room units) bind like encounters.
* The encounter simulator (`BezgelorWorld.EncounterSim`, with Kraggar's
  `EncounterSim.Raid`) runs the raid: `Raid.composition/2` takes the tanks and
  healers a raid's guides ask for (20 = 2 tanks, 5 healers, 13 damage
  dealers), a raid instance runs as one, adds are seen within 130 m, a
  council's units engage it; the strategy behaviour gained two optional
  callbacks, `dodge_chance/3` and `safe_spot?/3`. `Strategies.GeneticArchives`
  plays the six bosses. Nothing the Stormtalon's Lair or Kraggar runs use
  changed its behaviour.
* Data: `tools/research/genetic_archives.py` writes everything above into
  `genetic-archives.json` and event 159 (canonical `provenance` / `basis`).

## Tuning (Level 3): simulator results

Published: `docs/community/test-reports/genetic-archives-sim-2026-10-12.md`
(and `.json`). Twenty bots, `EncounterSim.Raid.composition(20, healers: 5)`
(2 tanks, 5 healers, 13 damage dealers), level 50 in dungeon gear, one pull
per boss (one invocation each, merged with `SIM_PREVIOUS`).

| Boss | Health (normal) | Damage scale | Result | Deaths | Retail evidence |
|---|---|---|---|---|---|
| Experiment X-89 | 5,792,504 (wiki x 0.25) | 0.06 | killed 3:18 | 11 (falls) | the floor: 21 destructions (Globule 12, Shockwave 8, Strain Bomb 1) of 61 platforms before the soft enrage |
| Kuralak the Defiler | 10,150,603 (x 0.35) | 0.1 | killed 6:21 | 1 | before the fifth Cultivate (16 eggs) at 6:32; phase 2 at 0:55; Vanish twice, 14 cocoons freed, DNA Siphon interrupted 4 times |
| Phagetech Prototypes | 3,825,775 each (x 0.45) | 0.1 | killed 6:02 | 0 | inside the 585 s berserk; the full rotation twice |
| Phage Maw | 8,258,275 (x 0.45) | 0.1 | killed 6:02 | 0 | two air phases and Craters survived in the shield; RaidCore's 20/49/78/104 s |
| Phageborn Convergence | 2,500,000 each (4,500,000 at x 0.45: no kill in 9:00, 16 deaths) | 0.05 | killed 6:13 (2026-10-14 report) | 0 | midphases at RaidCore's 87 s, then 60 s |
| Dreadphage Ohmna | 11,025,000 (x 0.45) | 0.1 | no kill in 9:00, 52 % | 11 | two submerges; four cores drained |

Findings that changed the build (each in the designed values):

* 0.08, Stormtalon's scale (#169), left the bosses harmless at level 50
  Raid Prime; 0.15 killed most of the raid in two minutes; 0.1 holds, X-89 0.06
  (his frontal casts follow whoever he last cast at), the Convergence 0.05.
* At the wiki's health the bots (about 0.4 of a launch raid's damage) took
  11.5 minutes on X-89, and the floor ran out first: health = the wiki's x 0.45,
  X-89 x 0.25, Kuralak x 0.35 (her eggs).
* X-89 needed a raid that respects the floor: the tank on the outer ring, the
  raid behind the boss, every move and dodge over standing platforms. Falls
  (knockbacks, gaps) are still the main cause of death.
* Kuralak reset when an incubated tank left her nobody to fight: her two
  highest threats are no longer incubated; cocoons can be killed as well as
  interrupted (Putrid Discharge is timed by the script).
* Adds that outlived their mechanic got designed health (bombs, the
  Singularity, Ohmna's adds), and every script spawn the raid fights takes the
  raid's faction (1209).

The Convergence was killed later (#331; `genetic-archives-sim-2026-10-14.md`). Not reached: Ohmna's kill (enhancement #212 and the build
status's leftovers): at 7,000,000, 5,000,000 and 3,000,000 the raid left her at 32, 27 and 22 % with 8 to 19 deaths. X-89, the Prototypes and Phage Maw were measured at
commit 6408e7cc, Kuralak, the Convergence and Ohmna at cb28f428 and after;
the changes in between touch only Kuralak's eggs, Ohmna's drain and the
Convergence's damage.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/genetic_archives_test.exs`
  (19): the data (every script labelled and bound, spells and creatures exist,
  Level 1 facts, event 159, tuning), X-89's floor geometry, and zone tests in
  a real raid instance with the client oracle on every packet: the spawns
  (tuned health, Ohmna sealed, bots inactive, the roster, the pillars), each
  boss's mechanics, the map script (teleporter, Immortal and Skywalker, a
  saved instance).
* `apps/bezgelor_world/test/e2e/genetic_archives_session_test.exs`: six
  headless clients form a group, convert it to a raid, enter world 1462, kill
  X-89 and Kuralak with their mechanics triggered; both objectives succeed and
  every member's weekly lockout holds both encounters. Packets checked by the
  oracle, sampled.
* `apps/bezgelor_world/test/encounter_sim/genetic_archives_sim_test.exs` (tag
  `encounter_sim`, on demand): the published run.

## Admin and observability

* `/admin/scripts` shows the raid's map script and every encounter's state
  per instance (the floor of X-89, Kuralak's eggs, the Prototypes' rotation,
  Phage Maw's stage, the council's midphase, Ohmna's cores); Trigger hook
  drives any of them. `/admin/instances` lists raid instances and lockouts.
* GM: `!instance enter 1462`, `!script damage <percent>` on the selected unit.
* Logs `[Raid]` (map script), `[Script]` (bosses), `[EncounterSim]`.
* Events (`Bezgelor.Events.emit/2`): `encounter.engaged / phase / enrage /
  reset / defeated` (the runner), `encounter.mechanic` (platforms destroyed,
  falls, vanish, cocoons, power-ups, bots destroyed, the shield, bombs, air
  phase, Crater, midphases, the end phase, cores, submerges, Maws, the seal,
  challenges lost), `instance.completed`.

## Open questions (need the client)

1. X-89's platforms are map props: do they stand where our grid puts them
   (61 hexes, 19.05 m apart around WL 39289)? A tester standing on a real
   platform that our model thinks is gone dies. A lead, not yet checked here: a
   contributed world database (michaeln23) places 15 X-89 platforms that a
   review found to fit a 19.05 m hexagonal lattice through our anchor (0.18 m
   residual) but turned 90 degrees from ours (pointy against flat sides along
   the axes); how far the floor extends is not in that data.
2. The start (WL 24083) and the Act 2 arrival (WL 36754): are they on the
   floor of the right rooms?
3. Kuralak's outer pillars and the lasers' rotation; whether Outbreak's gaps
   line up with the inner pillars from her facing.
4. Phage Maw's batteries: in retail an action-bar throw (56780/57760). Does the
   client show anything when a battery is "picked up" by walking onto it?
5. The Prototypes' health: shared or separate (open question 6 of the doc).
6. Ohmna's platform tiles and goo.

## Client test checklist

Tester: Exile Warrior; GM commands on. Solo is enough (the bosses are tuned for
twenty: use `!script damage` to move along).

1. `!character level 50`, `!instance enter 1462` (accept the game mode dialog:
   raids are veteran only). Expected: the Corrupted Archives, the tracker "From
   Archives into Armies" with "Defeat the Fetid Miscreation".
2. X-89 (`!tele coordinates -1147 -111 -480 1462`): attack him. Expected: a
   knockback shout, the bridge squares, a line at you (Shattering Shockwave),
   circles on the floor. Report whether you fall where the server says a
   platform went (`/admin/scripts`, X-89's `hexes`).
3. Kuralak (`!tele coordinates 169 -110 -470 1462`): ten pillars; she vanishes
   behind an outer pillar shortly after the pull; find her and Kick her: she
   returns. `!script damage 31`: phase 2; Outbreak (8 s): stand behind a
   pillar. Cultivate (73 s): a cocoon on you, you can't act; another player
   interrupts it.
4. The Fetid Miscreation (`!tele coordinates -464 -93 -470 1462`): kill it; a
   teleporter appears; step on it: you are in the Act 2 hub.
5. Prototypes (`!tele coordinates 1848 -306 -100 1462`): the Commander fights,
   the others stand; after 20 s a second powers up. Phage Maw
   (`!tele coordinates 3734 -305 -90 1462`): he can't be hurt; walk onto the
   batteries around the room, then into a generator.
6. The four Malfunctioning minibosses (NW 2625 -331 -377, NE 2962 -331 -376,
   SW 2625 -331 135, SE 2962 -331 134), then Ohmna (`!tele coordinates 2793
   -446 -90 1462`): before them she can't be hurt; after, she fights; leeches
   appear at the cores. Kill her: the event ends, the exit portal appears;
   right-click it.
7. `/raidinfo` (or the lockout window): the kills are saved until Wednesday.
8. Portal: `/admin/scripts`, world 1462: the map script and the bosses' states.

## Issues

Filed (`enhancement`): #208 X-89's platforms and Ohmna's tiles from the map;
#209 the Prototypes' phase realm (ChangePhase) and Phage Maw's action-bar
throw and harpoons; #210 minibosses and trash to Level 2, positions from a
capture; #211 Kuralak's laser spin and contamination, Convergence leftovers,
timings against video; #212 simulator: damage per spell, healer bots, raid
falls, and the Convergence and Ohmna kills. Related: #169 (tuning kept per
encounter), #171 (simulator follow-ups).
