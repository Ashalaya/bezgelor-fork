# Scientist datacubes and experimentation (design note)

Status: datacubes **played** by the day-one bot (`DayOne.ScientistPlan.datacube_plan/3`); experimentation
**modelled** (the server sends the code, the client scores it), not yet played by the
bot. Evidence: the first Scientist path-interleave run, missions 2167, 3103
(Exile, episodes 50 and 121), 2375, 1877 (Dominion), and experiments 3107, 3208, 1878.

## Datacube discovery (24)

* The server counts each distinct datacube (`Datacube` type 0 of the mission's zone) held by a creature
  (`Creature2.datacubeId`) that the player activates; `needed_for/1` is the number of such cubes in the zone.
* Mission 2167 (Galeras, 20 cubes) has a live holder for every cube in world 51; the holders are spread over about
  2.5 km, more than the default 300 s slice covers, so a run reports it stuck, not unsupported. The bot found cube
  33 in its e2e (one minute slice).
* **Gap:** mission 3103 (Whitevale zone 137) counts 31 cubes but only 23 have a holder that spawns in world 51
  (8 held by creatures with no spawn in the data), so the mission cannot be completed. Reported with both numbers.
* Odd, left alone: `PathHooks.datacube/5` records a cube as found for the session even when no discovery mission
  of the zone is open, so a mission accepted afterwards cannot count it until a relog.

## Experimentation (22)

* The table holds the number of attempts (`PathScientistExperimentation.numAttempts`, 5 to 7) and a pattern table
  (`PathScientistExperimentationPattern`); the client plays a pattern game against a code the server sends.
* ServerPathScientistExperimentationInvoke carries the code: four pattern ids (16 bytes, little-endian uint32).
  The client (handler 0x140618ed0) keeps them as the answer and offers their distinct ids plus the experiment's other
  patterns, up to four. It scores each attempt itself (0x140619220: exact, right pattern in the wrong place, or
  wrong) and sends ClientPathMissionAttemptScientistExperimentation with the four choices only when all four are
  exact. After the last attempt the retry button interacts with the unit again, which opens a new window.
* The server draws the code from the experiment's patterns at random (`Scientist.experiment_code/2`, designed,
  `docs/design/designed-values.md`, "Experimentation") and completes the mission when the choices equal it. Earlier it
  sent zeros, so one choice had no pattern (a Lua error on clicking it) and the code could not be solved.
* The bot does not play it yet: it reports `path_mission_unsupported` with the experiment's unit (for example 58274
  "XAS Microscope" for experiment 37, one spawn in world 51). Playing it now only needs the code from the Invoke.
