# Check headless walks against client geometry

The server can accept a straight walk through scenery. Use `world_trace.py` to
[check an ordinary Day One run](#check-an-ordinary-day-one-run) or a proposed walk.
For a connected Python bot, [check each leg before sending it](#check-a-walk-before-sending-it).
Both use the world ID and XYZ positions to locate the relevant client files. Adding a route
requires no changes to the checker. The offline commands never connect to a realm,
change a character or write extracted geometry.

## Get started

1. From the repository root, use Python 3.11 or newer and an isolated environment.
2. Point `WILDSTAR_CLIENT_INDEX` at your own build 16042 `ClientData.index`. The matching
   `ClientData.archive` must be beside it. Keep the client files and local traces outside Git.
3. Run a four-metre walk that crosses a tile boundary in Arcterra. Expect `clear`.
   On Windows with PowerShell, the commands are

   ```powershell
   python -m venv .tmp/walk
   $python = '.\.tmp\walk\Scripts\python.exe'
   & $python -m pip install -r tools/traversal/requirements.txt
   $env:WILDSTAR_CLIENT_INDEX = 'C:\Program Files (x86)\NCSOFT\WildStar\Patch\ClientData.index'
   & $python -I tools/traversal/world_trace.py --index $env:WILDSTAR_CLIENT_INDEX --world 3335 --start 510 -853.125 2 --to 514 -852.75 2
   & $python -m unittest discover -s tools/traversal -v
   ```

   On Linux with a local copy of the same data, use

   ```sh
   python3 -m venv .tmp/walk
   .tmp/walk/bin/python -m pip install -r tools/traversal/requirements.txt
   export WILDSTAR_CLIENT_INDEX=/path/to/Patch/ClientData.index
   .tmp/walk/bin/python -I tools/traversal/world_trace.py --index "$WILDSTAR_CLIENT_INDEX" --world 3335 --start 510 -853.125 2 --to 514 -852.75 2
   .tmp/walk/bin/python -m unittest discover -s tools/traversal -v
   ```

   Without client files, leave the variable unset and run only the unit test command after installing NumPy.
   Check the skip count. The archive tests run only when the variable is set.

Repeat `--to X Y Z` for each waypoint. Y is the height of the feet. A second control on
the same map should report `blocked` at rock 7113101 and exit 1.

```powershell
& $python -I tools/traversal/world_trace.py --index $env:WILDSTAR_CLIENT_INDEX --world 3335 --start 404 -846.875 126 --to 412 -845.875 126
```

## Check an ordinary Day One run

1. Add `DAY_ONE_WALK_TRACE` to the environment of a [Day One test](../../apps/bezgelor_world/test/e2e/day_one_test.exs).
   Choose a new absolute filename ending in `.jsonl` for each test. Parallel lanes in one test
   can share it. The file contains positions, world, instance, build and interruption codes.
   This example runs a short test from the repository root on a configured Linux test server.
   It skips the optional Windows packet parser.

   ```sh
   out=$(mktemp -d)
   (cd apps/bezgelor_world && REQUIRE_DATABASE=1 REQUIRE_CLIENT_DATA=1 \
     DAY_ONE_WALK_TRACE="$out/walks.jsonl" DAY_ONE_REPORT_DIR="$out/reports" \
     DAY_ONE_ORACLE=0 DAY_ONE_TIME_BUDGET=100 DAY_ONE_MODES=strict \
     mix test test/e2e/day_one_test.exs --include day_one --seed 0)
   ```

2. Check that the test ran and passed. A failed or interrupted process can leave an
   incomplete file. Each line records one leg, beginning with the bot's starting position
   and continuing with the positions it sent. Turns in place are omitted. The recorder
   marks interrupted legs as unknown and keeps separate walks apart across teleports.
3. Copy `$out/walks.jsonl` to `.tmp/walks.jsonl` on the machine with the client files.
   Use the environment from [Get started](#get-started).

   ```powershell
   & $python -I tools/traversal/world_trace.py --index $env:WILDSTAR_CLIENT_INDEX --file .tmp/walks.jsonl
   ```

The report lists one-based records and zero-based segments within each walk.
Exit 0 means all walks cleared. Exit 1 means at least one blocked. Exit 2 takes
precedence if anything is unknown, including empty input. Check `totals` in all cases.
`surface` identifies terrain, a structure or a prop. Check `initial_height_mismatch`
before attributing a failure to an obstacle. An unreachable floor at the initial
position can invalidate the entire walk. A missing location means the checker could
not assemble a reliable scene. A clear prediction does not confirm retail behavior.

On 2026-12-13 three parallel strict lanes produced 46 walks with 1,455 movement
segments in worlds 426, 990 and 1387. Of those, 11 cleared, four were unknown and
31 failed the geometry check. Four failures involved props. The remaining 27 involved
terrain, including nine starting height mismatches. The server test completed successfully.
These counts describe that run and can change as bots choose different destinations.

## How geometry is selected

`World.tbl` maps a world to its map assets. In build 16042, 1,767 world IDs share
115 maps with 14,542 full-detail tiles. These counts describe available files.
Several IDs share a map and individual walks can still lack coverage. The checker
loads only the tiles touched by the moving body, resolves nested group placements,
and reads structure manifests, dressing props and model collision arrays. It retains
multiple floor heights so that a tunnel can pass under terrain. Split legs crossing
more than 16 tiles. Use the [designed values](../../docs/design/designed-values.md#headless-walking-tests)
for the body, sampling, tile and cache limits.

For a manually observed two-state door, append `--door PROP_ID STAND_STATE` to the
coordinate command. Only states 3 and 4 are accepted. Day One's geometry trace does
not capture door state. When a possible moving mesh intersects that walk, the result
is unknown. The checker also leaves missing files, unrecognized layouts and missing
floor support unverified. It does not simulate NPCs, animation, quest phasing, water,
jumps, slides or a character's ability to steer around an obstacle.

## Run the crossing checks

The remaining location-specific commands are calibration and replay fixtures. Run
`& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX pilot`
in PowerShell for the upper lab.

The pilot returns JSON. Exit 0 (`matched`) requires all 13 crossing and console checks and all four
`approaches` to agree with the baseline. Exit 1 means a mismatch. Exit 2 means the baseline could
not be checked. All results are offline predictions. The Windows walks tested separate sections.

| Ground-following plan, X and Z in metres | Expected with 0.60 m steps | Expected with 0.50 m steps |
| --- | --- | --- |
| Center, (0, −215) to (0, −50) | Blocked near prop 4911 outbound and 4517 on return | Same |
| West, via X = −30 at Z = −172, −137, −127 and −95 | Clear both ways | Step blocks both ways |
| East, via X = 30 at the same Z values | Clear both ways | Step blocks both ways |
| Approach the west console from (0, −215) toward (−29.66, −187.13) | Blocked near prop 4925 | Unchecked |
| Entrance, (0, −304) to (0, −215) | Clear both ways | Unchecked |
| Pad, (0, −50) to (0, 0) | Clear both ways | Unchecked |

### Windows calibration on 2026-12-12

Eleven separate forward walks used a test character in world 2173 on a private realm with build
16042. The operator placed the character before each walk, outside the quest sequence. Each walk used
forward movement without steering or jumping. The server sampled the character's changing position
about four times a second. A player reported contact or passage. Measurements below are rounded.

| Walk | Observed in the Windows client |
| --- | --- |
| Center from Z −168 and −92 | Stopped near Z −165.58 and −95.23, each within 0.2 m along Z of the prediction. The character also slid sideways. |
| West and east at X ±30 | Crossed both ramp lips both ways. The diagonal legs at either end were outside these four walks. |
| Diagonal toward the console from X −23.73, Z −192.70 | Made contact, slid sideways and continued about 2.9 m off the initial line. The straight line is blocked. |
| Entrance and pad | Walked each way over both transitions without jumping. |

The original model rejected the two entrance walks, both pad walks and part of the path after the
console slide. Short steep transitions and ramp contact at the feet accounted for these discrepancies.
After calibration the checker accepted all 11 **recorded** paths. A path that ends at a barrier can
be clear up to the stopping point. Check the attempted continuation separately. The checker detects
contact on a proposed line and does not predict sliding. Prop identities come from the model.

These observations helped tune the model. They do not establish the client's exact body dimensions,
maximum step, quest phase behavior or dynamic door states. The offline command always reports
`client_confirmed: false` for new runs.

## Find a ground-following Bot Kit route

Run from the entrance to the pad and back with the same PowerShell setup. The bot runs offline at
its normal pace. Each command can take about a minute.

```powershell
& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX crossing
& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX crossing --return
```

The planner tries the center line, west ramp and east ramp in order. Use `--via west`, `--via east`
or `--via center` to try just one. It projects each plan from the entrance (0, −304) to the pad (0, 0)
or in reverse. It keeps turns and changes in height, then replays the resulting XYZ waypoints using
Bot Kit's movement writer. The second check catches shortcuts through walls and height errors
introduced by straight-line interpolation.

Exit 0 (`clear`) returns the first verified offline route. The first `waypoints` entry is the
modeled start. Subsequent entries are Bot Kit destinations with a 1 cm arrival radius. The
`attempts` list distinguishes failures during planning from failures on actual encoded positions.
Exit 1 (`blocked`) means every attempted route hit a modeled obstacle. Exit 2 (`unknown`) means no
route was verified and at least one check was inconclusive. Both failures omit the waypoints.

The three candidates cover this one passage. Other paths may exist. A successful offline replay
does not demonstrate connected play, door operation or quest credit.

## Check Bot Kit's straight-line movement

Run two parallel eight-metre walks from PowerShell. Both should emit 11 positions including
the final stop, with Z = −160 in the last message. The first intersects monitor 4911 (exit 1).
The second clears the static check (exit 0).

```powershell
& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX botkit --start 0 -151.9 -168 --to 0 -151.9 -160
& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX botkit --start -30 -151.9 -168 --to -30 -151.9 -160
```

The offline test runs [Bot Kit](../botkit/README.md) at its ordinary walking speed. It decodes
the outgoing movement messages in memory in place of a network connection. Repeat `--to X Y Z`
to walk through multiple destinations. Each leg must produce movement. The tool checks the
emitted XYZ trace, including changes in height, after Bot Kit finishes. The `last_sent` field
is the final encoded position. The `leg` field counts intervals between positions, including
stop messages. One `--to` can produce many intervals. There is no server acknowledgement or
client physics in this run.

## Check a walk before sending it

`CheckedBot` is an opt-in subclass of [Bot Kit's Bot](../botkit/README.md). Install the
traversal requirements and set the client index as above. To test the guard locally without
logging in, run the following from the repository root. The archive tests need the index.

```powershell
& $python -B -m unittest discover -s tools/traversal -p test_checked_bot.py -v
```

For a connected test, import the helper from the checkout and use it in place of
`Bot`. The bot selects the current world after login and after each world change.
You can optionally pass `world_id` to restrict it to a single world.

```python
import os
import sys

sys.path.insert(0, "tools/traversal")
from checked_bot import CheckedBot, WalkRejected

async def walk(host, email, password, name, destination):
    async with CheckedBot(host, index=os.environ["WILDSTAR_CLIENT_INDEX"]) as bot:
        await bot.login(email, password)
        roster = await bot.characters()
        await bot.enter_world(next(c for c in roster.characters if c.name == name))
        try:
            return await bot.move_to(destination, within=0.01)
        except WalkRejected as error:
            print(error.status, error.result or str(error))
            raise
```

Use a test character. The example sends real movement when the path is clear.
The helper opens the archive once, requires movement control of a living player and previews
the full leg at the current update interval, requested speed and arrival radius. It checks
the encoded XYZ positions, including the stop. A blocked or unknown preview raises
`WalkRejected` before any movement. Its `result` contains the failing sample when available.

For a two-state door that could affect the walk, the bot needs one visible door
bound to the placement. It selects the first mesh for stand state 3 and the second
for 4. This ordering matched the mine door and remains an estimate elsewhere.
Wait for the animation to finish before crossing. A relevant state change during a walk
halts further progress. The bot can send a stationary stop at the last written position
while it still controls the same player there. It discards a stale walk after a teleport,
server correction or loss of control. A malformed tracked update can require re-entering
the world. Allow up to one extra second for a stationary stop after cancellation or timeout.
If the stop stalls, further walks are refused until the world reloads. A partially sent
walk cannot be undone. Recheck the character before retrying.

This applies to `move_to` and the walk in `move_near`. Raw messages, other clients and the
default Bot are unchanged. The server can still accept impossible movement. A clear prediction
does not model animation, sliding, hostile creatures or the time before an update arrives.

On 2026-12-13 a private realm reported the door shut. The guarded bot rejected the crossing
from the chamber at prop 884629, sent zero position messages and stayed at the start. After
lever activation and a pause for the door to open, the bot sent 22 position messages each
way including each stop. The server recorded both endpoints within 1 mm of the plan.
The [four Windows walks](#windows-mine-walks-on-2026-12-13) independently checked contact
and passage.

## Compare Day One with the server

1. In a checkout with the test database and build 16042 tables configured, run the opt-in test from
   the repository root. Use a new empty output directory for each run.

   ```sh
   out=$(mktemp -d) || exit 1
   echo "$out"
   (cd apps/bezgelor_world && EXOLAB_WALK_DIR="$out" REQUIRE_DATABASE=1 REQUIRE_CLIENT_DATA=1 \
     mix test test/e2e/exolab_prime_walk_test.exs --seed 0)
   ```

2. Verify one test ran and passed. With `EXOLAB_WALK_DIR` unset the test skips. Copy only
   `center.json` and `west.json` from that directory to a fresh local folder if the archive is on
   another machine. Keep both files outside Git.
3. Run the comparison on the computer with the client archive. In PowerShell, using the environment
   from the crossing checks and a local copy of the pair in `.tmp/day-one`, run

   ```powershell
   & $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX day-one .tmp/day-one
   ```

The [server test](../../apps/bezgelor_world/test/e2e/exolab_prime_walk_test.exs) creates a temporary
character in the database sandbox. It positions the character before each walk and checks the start
and finish in the same instance. Each trace contains the starting position and the coordinates decoded
from Day One's outgoing movement packets. A correction or world change during a walk fails the test.

The server currently accepts both eight-metre walks. Exit 0 (`matched`) requires the checker to
block the center line at prop 4911 and clear the west line. Exit 1 means the model disagrees.
Exit 2 means the comparison is incomplete. The two checks are separate so the test server can run
without the client archive. The offline step cannot establish which server accepted a trace.

### Walk to the pad and back on the test server

1. Save an outbound crossing on the computer with the archive. Use PowerShell 7 and the same
   environment as above. Choose `--via east` for the other ramp.

   ```powershell
   & $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX crossing --via west > .tmp/crossing.json
   if ($LASTEXITCODE) { throw 'The outbound plan did not pass.' }
   ```

2. Copy the JSON to the test machine and set `EXOLAB_CROSSING` to the absolute filename there.
   Repeat the Day One test above with this variable exported in the shell. A single placement at
   the entrance precedes the full walk. Day One follows the destinations to the pad and then
   follows the same list in reverse. The test checks the server position and instance at both
   ends. The recorder runs through the turnaround.
3. After a successful test, copy all three files from the output directory, including
   `roundtrip.json`, into a fresh folder on the archive computer. Replay the captured positions
   against the same outbound plan.

   ```powershell
   & $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX day-one .tmp/day-one-full --crossing .tmp/crossing.json
   ```

With `--crossing`, exit 0 also requires an uninterrupted trace along both halves of the plan,
including the waypoint at the pad. The checker verifies forward progress along each leg, checks
the Day One movement budget and tests the encoded XYZ segments against static geometry.
A missing turn, incomplete export or mismatched plan gives exit 2. An obstruction gives exit 1.
The Windows character has walked sections of the passage. The connected round trip uses a bot.

## Check a lab calibration trace

Save the initial XYZ position followed by each proposed XYZ position, in order, for one continuous
walk in the same instance. For example, save the following as `.tmp/walk.json` for a short test.

```json
{"world_id":2173,"build":16042,"mode":"walk","positions":[[0,-152.12,-215],[0,-152.12,-214]]}
```

```powershell
& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX trace .tmp/walk.json
```

A trace checks the straight segments between samples, including their supplied heights. The pilot
instead projects the XZ plans onto the floor. Widely spaced markers can describe a valid plan while
the interpolated heights on a bot's actual walk fail. Use `--step 0.50` after the filename to compare
the lower step limit.

| Exit | Trace status | Interpretation |
| --- | --- | --- |
| 0 | `clear` | The static estimate allows this path. |
| 1 | `blocked` | Inspect the reported leg, position, reason and source. |
| 2 | `unknown` | The input, coverage or floor evidence is insufficient. Do not count a pass. |

`leg` starts at zero. A positive source identifies a local dressing prop. A negative source indexes
the five sectors in [exolab.py](exolab.py), starting at −1. A body hit names one collider in the first
blocked sample interval, with the position at its end. Multiple colliders can share that interval.

Split recordings at jumps, forced moves, teleports, relogs and world or instance changes. The tool
cannot infer those events from coordinates. A GM shortcut on a measured leg invalidates a traversal
claim. Check speed, the server's resulting position, interactions and objective credit independently.

## Compare with a Windows client

1. Use a spare character on an isolated test realm. Record the server revision, client build, quest
   phase and movement buffs. The [instance definition](../../apps/bezgelor_data/priv/data/instances/drusera-micro-instances.json)
   lists the level 22 portals for quests 8869 and 8870. Confirm world 2173 with `/c where`.
2. Walk unmounted at normal speed without jumping. Try the center line from both ends, then walk each
   ramp in both directions. Test the entrance and pad separately. Use the route table above.
3. At each obstruction, stop and copy the output of [`/c where`](../../apps/bezgelor_world/lib/bezgelor_world/where.ex).
   Record direction, facing, visible obstacle, door state, whether jumping helps and the last reachable
   point. Mark inaccessible starts as untested. Record a successful endpoint for each clear leg.
4. Compare those observations with the pilot, keeping assumed and observed values separate. Resolve
   disagreements before using the model to gate bot routes. A reported Z alone cannot identify a prop.

## Compare the Explorer Door in First Strike Mine

1. Run the [Final Showdown test](../../apps/bezgelor_world/test/bezgelor_world/zone/final_showdown_test.exs)
   on the test server with build 16042 data. The output filename must be new.

   ```sh
   out=$(mktemp -d) || exit 1
   echo "$out"
   (cd apps/bezgelor_world && EXPLORER_DOOR_TRACE="$out/door.json" REQUIRE_CLIENT_DATA=1 \
     mix test test/bezgelor_world/zone/final_showdown_test.exs --seed 0)
   ```

2. After the test passes, copy `door.json` to the archive computer under `.tmp`. Use the
   PowerShell environment above.

   ```powershell
   & $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX door .tmp/door.json
   ```

The script test observes creature 17462 on prop 884629 in world 51 with quest 3930 accepted.
It checks the initial creation packet and the door's updates after activating the lever and firing
the close timer. The timer is triggered directly. The two coordinates in the export are the
standing positions used by the lever tests on opposite sides. No character crosses the door here.

The offline check sweeps the standing body between those points for each settled door state.
It uses the two collision meshes of the placed rock in `map/eastern/eastern.3847.area`.
The mapping is derived from the server's State0 and State1 values and the rock's raised and
lowered geometry. There is no prediction for movement during the animation.

| Server observation | Stand state | Mesh index | Expected contact |
| --- | --- | --- | --- |
| Initially closed | 3 | 0 | Yes |
| Lever activated | 4 | 1 | No |
| Close timer fired | 3 | 0 | Yes |

Exit 0 requires all three states, the expected contact sequence and no contact at either endpoint.
Exit 1 means a mismatch. Exit 2 means incomplete evidence or unsupported data. The result always
includes `traversal_verified: false`. The mine floor, nearby rocks, other props and the quest's
portal are outside this check. A missing collision with the open door does not certify passage.

## Walk through the mine door

Use the same server export to check a separate 18.34 m path through the opening. The two lever
positions identify the server test. The walk itself runs between the mine floor at
(3937.5, −1045.167, −3844.5) and the chamber side at (3920, −1044.878, −3850).

```powershell
& $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX mine .tmp/door.json
```

Bot Kit generates a walk in each direction offline. Replay the same encoded positions against
the closed, open and reclosed door. The check includes the two interior sectors of layout
318454, its dressing and the moving rock in its settled state. The floor includes a rock pile.
The default body and this line are the entire scope. The results omit moving creatures,
quest phasing, animation and any other route through the mine.

| Exit | Result | Meaning |
| --- | --- | --- |
| 0 | `matched` | Both starts are clear. Prop 884629 blocks the body both ways when closed and both walks clear when open. The observed states are 3, 4, 3. |
| 1 | `mismatch` | A state, endpoint, blocking object or crossing differs from the expectation. |
| 2 | `unknown` | The evidence, geometry or path is unsupported. |

Each row gives the first failing sample or the final position, plus the number of positions
Bot Kit sent for the whole walk. A blocked row means the bot would have kept sending positions
through the rock. The server observation establishes the door sequence only. The
[Windows walks](#windows-mine-walks-on-2026-12-13) checked the two settled states separately.

## Compare connected Day One walks through the mine

The [mine walk test](../../apps/bezgelor_world/test/e2e/mine_walk_test.exs) uses the same
straight line. It puts a disposable character on the chamber side once. The bot walks to the
mine and back with the door closed. The test checks that the chamber lever is within the
client's activation range, activates it through the zone and repeats the round trip with
the door open. It checks the server's door state and character position at each end.
It exports coordinates from the movement messages.

1. On the test server with build 16042 data and the test database, run

   ```sh
   out=$(mktemp -d) || exit 1
   echo "$out"
   (cd apps/bezgelor_world && MINE_WALK_DIR="$out" REQUIRE_DATABASE=1 REQUIRE_CLIENT_DATA=1 \
     mix test test/e2e/mine_walk_test.exs --seed 0)
   ```

2. After the test passes, copy `walks.json` from that directory to the archive computer
   under `.tmp`. In the PowerShell environment above, run

   ```powershell
   & $python -I tools/traversal/check_walk.py --index $env:WILDSTAR_CLIENT_INDEX mine-day-one .tmp/walks.json
   ```

The server accepts all four walks today. The replay expects **blocked, blocked, clear, clear**
in that order. Exit 0 means it reproduced the difference. Exit 1 means the collision results
differ. Exit 2 means the four walks were incomplete, inconsistent or outside known coverage.
The replay checks all 16 movement messages per leg, even those beyond a predicted collision.
The connected test uses the zone's door state. Use the separate `door` check for the viewer's
packet sequence and reclosure. Neither test exercises the Windows client's response to the door.

## Windows mine walks on 2026-12-13

On a private realm, a player used the build 16042 Windows client for four separate walks in
world 51. Each started at one of the two modeled endpoints facing the other. The player held
W without steering or jumping and reported contact or passage. The server sampled changing
positions about four times a second and checked the door state around each walk.

| Start | Door | Player observation | Forward progress | Largest sideways offset |
| --- | --- | --- | --- | --- |
| Chamber | Shut | Hit the rock and slid | 3.64 m | 3.34 m |
| Mine | Shut | Hit the rock and slid | 3.64 m | 3.04 m |
| Chamber | Open | Walked through | 16.12 m | 0.30 m |
| Mine | Open | Walked through | 20.11 m | 0.33 m |

Progress is the final displacement along the intended horizontal line. Offset is measured
perpendicular to that line. The two closed walks used a level 3 Warrior. The player reported
dying to enemies near the second approach. The operator returned the character to the starting
world, then equipped and leveled it to 50 before the open walks. The chamber lever opened the
door. The operator reset the facing after lever use and placed the character for each walk.
The open walks crossed the opening, with one ending short of the far endpoint and the other
continuing beyond it.

On the shut approaches, the second changed position already showed lateral movement of
0.33 m from the chamber and 0.49 m from the mine. The first two changed positions bracket
0.06–1.70 m and 0.91–2.07 m of forward travel respectively. Day One's first blocked samples
at 1.43 m and 1.91 m fall within those intervals. These are coarse comparisons of the change
in course. The samples do not pinpoint the first contact.

All four outcomes agreed with the predictions for the intended directions. The full recorded
paths all leave the model's 1 cm corridor and return `unknown`. Replaying just the door
against the two open paths found that both would intersect the raised rock and neither
intersects the lowered rock. Replaying the already deflected closed paths missed contact
from the mine side. Preserve the attempted direction when evaluating a slide. The offline
tests still report `client_confirmed: false` for new runs.

## Lab scope and assumptions

The loader reads five interior sectors of `STR_Exolab_010` and dressing 6. The test covers the upper
passage within X ±42, Y −154 to −138, Z −310 to 17. The body must fit inside those bounds.
The [designed values](../../docs/design/designed-values.md#headless-walking-tests) describe the
floor sampling and conservative body sweep. Gaps smaller than the sampling distance can escape
detection. Tight diagonal corners can block the box even if a round character would fit.

Only the first prop mesh state is modeled. Dynamic doors, quest phasing, moving objects, swimming,
jumps and the Genesis Chamber require other evidence. The packet parser and server movement budget
cannot settle these questions.
