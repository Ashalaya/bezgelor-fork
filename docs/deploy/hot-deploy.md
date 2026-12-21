# Hot deploy

## Policy

* **Logic-only changes are hot-deployed at any time, without a maintenance window.** A change that
  `tools/deploy/hot_check.py` classifies as HOT (pure functions, packet handlers, spell and combat logic, quest
  rules, portal pages) is loaded into the running server. Connected players stay connected.
* **Anything classified RESTART waits for the maintenance window** in production: configuration, dependencies,
  migrations, static game data, supervision, the shape of process state. On the testing server it is deployed with
  a restart whenever convenient.
* A failed hot deploy changes nothing that players notice: the load is refused before anything is loaded, or the
  previous modules are loaded again (production falls back to a restart of the previous release only if that fails).

Over the 300 most recent commits at the time of writing, 128 changed the running server: 56 were HOT and 72 needed a
restart. 42 of those 72 needed it only because they changed static game data ([Static data](#static-data-at-runtime)).

## Steps

### Testing server (`mix phx.server`)

Once, on the server: [Enable it on a testing server](#enable-it-on-a-testing-server). Then, from a checkout:

```bash
deploy/bin/bezgelor-deploy-hot --host tester@test.example.org --dry-run origin/main   # classify only
deploy/bin/bezgelor-deploy-hot --host tester@test.example.org origin/main
```

The script reads the running build from `/health`, classifies running..commit, and when HOT sends the commit,
compiles it on the server, loads the rebuilt modules and waits until `/health` reports the new build. Exit status 3
means the change needs a restart (nothing was changed on the server); 4 means the commit is checked out but the
compile, the load or the health check failed twice (the server runs the old code from a newer checkout: restart it).
`--fallback CMD` runs `CMD COMMIT` (the restart deploy) in either case; `--hot-only` never does.

A failed step names itself (`step compile`, `step load`, `step health`). The compile and the load are each tried a
second time after `BEZGELOR_HOT_RETRY_WAIT` seconds (default 5) before exit 4, because the change is already known to
be loadable and a restart disconnects players: a failed load changes nothing, so repeating it is safe, and a compile
resumes from what was built. The usual reason for a failed compile is memory (exit 137, "killed:
out of memory?" in the step message; the journal says "killed by the OOM killer"). The community pages no longer
cause it: they are rendered one file at a time into `priv/community_docs/` (about 300 MB peak for all 240 files, 1 s
for one page) instead of being compiled into one 28 MB module (about 6.9 GB peak). If it still happens, give the
server's container more memory.

A private deploy script for a testing server can offer `--hot` and `--hot-only` by calling it first:

```bash
case "${1:-}" in
  --hot | --hot-only)
    mode="$1"; shift
    rc=0
    BEZGELOR_REMOTE_ENV="MIX_ENV=dev HEX_OFFLINE=1" \
      "$REPO/deploy/bin/bezgelor-deploy-hot" --host "$HOST" "${1:-origin/main}" || rc=$?
    [ "$rc" = 0 ] && exit 0                                   # loaded, no restart
    [ "$mode" = --hot-only ] && exit "$rc"                    # stop: deploy with a restart later
    [ "$rc" = 3 ] || [ "$rc" = 4 ] || exit "$rc"              # an error, not a "needs a restart"
    echo "falling back to the restart deploy" ;;
esac
# ... the restart deploy follows unchanged
```

### Production (a release)

```bash
deploy/deploy.sh --host <server> --instance production --dry-run hot v1.0.2
deploy/deploy.sh --host <server> --instance production hot v1.0.2
```

`hot` asks the server for the running release's commit (`bezgelor-release commit`), runs the classifier with
`--target release` and stops with its reasons (exit 3) when the change needs a restart. Otherwise it builds the
release on the server as `deploy` does and runs `bezgelor-release hot <id>`, which:

1. compares the new release with the running one and refuses (exit 3) when anything differs besides the modules
   and `priv` files of the `bezgelor_*` applications: dependencies, the runtime, `sys.config`, `runtime.exs`,
   `vm.args`, the cookie, consolidated protocols, static data, migrations, portal assets. The compiled game data
   (`priv/compiled`, written by `mix bezgelor_data.compile`) is byte-identical for identical source data, and its
   manifest has no build time, so a rebuild of the same game data passes this step; a difference there means the
   game data changed (`static game data (loaded into memory at start)`);
2. loads the changed modules into the running node (`BezgelorWorld.HotDeploy.rpc_release`, through
   `bin/bezgelor rpc`) and points the code paths of the `bezgelor_*` applications at the new release;
3. waits for `/health` (`HOT_HEALTH_WAIT`, 60 s), checks that it reports the new build, and checks again after
   `HOT_SETTLE` (15 s);
4. makes the new release `current` (the old one becomes `previous`), so a later restart runs the same code;
5. on a failure in 3, loads the running release's modules again and checks health; only if that fails too, restarts
   the release that was running.

No migration runs and nothing is restarted. `--local` builds cannot be hot loaded: only the build tree kept on the
server rebuilds just the changed modules (a fresh build differs in every dependency, and step 1 refuses it).
`bezgelor-release hot <id> --force` kills processes that still run old code instead of giving up (see
[How a module is replaced](#how-a-module-is-replaced)); a connected player's session can be one of them.

## What the classifier checks

`python3 tools/deploy/hot_check.py OLD NEW` (add `--target release` for production, `--json` for tools) prints
`HOT` with the modules that change, or `RESTART` with one line per reason. It reads only the git diff.

RESTART when the change touches:

| What | Why |
|---|---|
| `config/`, `mix.exs`, `mix.lock`, `mise.toml`, `rel/` | read when the node starts; new dependencies or applications |
| `apps/*/priv/repo/` (migrations, seeds) | run on the restart path, before the new code |
| `apps/bezgelor_data/priv/` (static game data) | loaded once ([Static data](#static-data-at-runtime)); the reason names the loader |
| native code, `@on_load`, ports | a NIF cannot be replaced in a running node |
| `application.ex`, `*supervisor*.ex`, `use Supervisor` | the supervision tree is built at start |
| a changed `defstruct` or Ecto schema field | values held by running processes keep the old fields |
| a process module (GenServer, `:gen_statem`, Agent): `init/1` or a function it calls | running processes were initialised by the old code |
| a process module: a state key the old code never used | `state.key` on an old process raises |
| a process module: a removed or changed `handle_*` clause head, or the `use GenServer` options | messages already in flight, child specs |
| a module that fills an ETS table or a `:persistent_term` read without a default at start | the table was filled by the old code |
| a telemetry handler attached as a local function | the next load would break it |
| portal assets, protocol implementations (`--target release` only) | digested and consolidated into the release |

A packet struct counts only when a process module keeps it in its own struct. Changes that are only comments,
`@doc` text or typespecs change no module. Tests, docs, tools and deploy scripts are not part of the running server.
Files compiled into modules (`priv/release_notes.json`, `docs/players`, the Field Kit add-on) are
HOT: the modules that embed them are rebuilt. `docs/community` is different: the `community_docs` Mix compiler
(`Mix.Tasks.Compile.CommunityDocs`) renders each changed file into `apps/bezgelor_portal/priv/community_docs/` after the
Elixir compiler, and the site reads the HTML from there, caching it by file modification time. A community page edit
therefore loads no module and restarts nothing: `mix compile` re-renders that file and the next request serves it
(`hot_check.py` prints it as a note, not as a module). A change to the renderer (`community_docs/markdown.ex`,
`pages.ex`) re-renders every page on the server's compile, still one file at a time, and the changed modules load
as usual. In a release the rendered files travel in the release's `priv`, which the hot load points the code path at.

A process module that changed without any of these signals is HOT and listed under `review`: the checks are
heuristics over the source (they follow the variable `state`, local calls and struct fields), so read the listed
changes before loading them.

### Examples

These run as tests (`tools/deploy/test_hot_check.py`, `HistoryTest`) on the repository's history:

| Commit | Verdict |
|---|---|
| Melee cones reach a unit against the caster (the cone fix) | HOT: `BezgelorWorld.Spell.Caster` |
| Clicked transport portals take the player through | HOT: `Interaction`, `Zone.Instance`, `Zone.PortalPads`; `Zone.Instance` listed for review (a new step in unit activation that reads existing state keys) |
| Regenerate the fidelity map (`guess_index.json`, data only) | RESTART: static game data, kept in memory by `BezgelorData.Guesses` |
| Bug reports and the audit log name their realm (two migrations) | RESTART: two migrations, four Ecto schemas |
| Inert scenery is passed through, not pressed | RESTART: new process-state key `inert_units` in `Zone.Instance` |
| Cast ids are unique across the server | RESTART: `defstruct` of `Spell.Caster` changed |

## How a module is replaced

`BezgelorCore.HotLoad.apply/2` does the loading; `BezgelorWorld.HotDeploy` finds the modules and records the new
build.

* **Which modules.** On the testing server, the modules whose `.beam` on disk differs from the loaded code after
  `mix compile` (`:code.modified_modules/0`); this includes modules rebuilt because a macro or a compile-time file
  they use changed. In a release, the `.beam` files of the new release whose code checksum differs from the loaded
  module's. Modules whose code did not change are not touched.
* **Two versions.** The VM keeps a current and an old version of each module. Loading makes the current version old;
  a module that still has an old version must be purged first, and purging kills the processes running it. The loader
  purges with `:code.soft_purge/1`, which refuses rather than kills, retries for 10 s, and then gives up and names the
  processes (or kills them with `force`).
* **All at once.** Every module is prepared first (a bad file stops the load before anything changes) and then
  loaded in one step (`:code.finish_loading/1`).
* **Fully-qualified calls.** A process moves to the new code at its next `Module.fun()` call. GenServer callbacks are
  always called that way, so a zone or a player connection runs the new `handle_*` at its next message, with its state.
  A process blocked in a `receive` inside a module function, or holding a `fn` made by the old code, stays on the old
  version until it returns; it blocks the next hot load of that module until then.
* **Caches.** Modules that compute a table on first use and keep it in `:persistent_term` under `{Module, ...}` have it
  cleared when they are loaded, so the new code computes it again. A module that reads its key without a default
  filled it at start; its cache is kept, and the classifier asks for a restart.
* **Stored spawn lists.** `Zone.SpawnDefs` keeps each open world's spawn definitions in `:persistent_term`,
  shared by the zones of that world. Its keys are not cleared on a load. A change to the data, to one of the modules
  that build the list or to a setting it reads gives a new key; the old lists stay, and a zone that starts later builds
  the new one. The extra memory is at most 89 MB per generation (all 17 worlds, measured), only for worlds whose zone
  starts again, and is freed at the next restart. Never call `SpawnDefs.prune/0` on a live server with players on it:
  every zone that holds the old list would get its own copy of it.
* **The build.** `/health` (`build`), the test cases page and the retest queue (`BezgelorWorld.BugReport.Deploy`)
  report the new commit. In a release the build id is the commit of `releases/<vsn>/release_info.json`, read once
  (`BezgelorCore.Build`, the id is then kept in `:persistent_term`). That file must be readable by the service's
  user: `build-release.sh` and `bezgelor-release` (install) make it so, and a server that cannot read it logs the
  path and the reason and reports `"unknown"`. A hot load into a release whose file is missing or unreadable records
  `"unknown"`, never the previous build's id. The deploy tool's health check compares the commit it expects with the
  build `/health` reports, either as the ten-character id or as the full commit.
* **Process state is not migrated** (`code_change/3` is not called). The classifier asks for a restart instead.

`deploy/test/hot-load-node.sh` rehearses this with a throwaway node (no database, no game ports): a GenServer keeps
its state across a load over loopback distribution, the build id moves, and a failed load exits non-zero.

## Enable it on a testing server

A server started with `mix phx.server` has no node name, so nothing can connect to it. Give it one, on loopback only,
with a cookie from the environment. Not applied anywhere by this repository.

1. The cookie, readable only by the server's account:

   ```bash
   install -d -m 0700 ~/.config/bezgelor
   umask 077; printf 'RELEASE_COOKIE=%s\n' "$(head -c 32 /dev/urandom | base64 | tr -d '/+=')" > ~/.config/bezgelor/node.env
   ```

2. The unit: in its `[Service]` section add the environment and replace `mix phx.server` in `ExecStart` by the same
   command started as a named node. For example, as a drop-in (`sudo systemctl edit bezgelor`):

   ```ini
   [Service]
   EnvironmentFile=/home/tester/.config/bezgelor/node.env
   Environment=ERL_EPMD_ADDRESS=127.0.0.1
   ExecStart=
   ExecStart=/bin/bash -lc 'cd ~/bezgelor && exec elixir --name bezgelor@127.0.0.1 --cookie "$RELEASE_COOKIE" --erl "-kernel inet_dist_use_interface {127,0,0,1}" -S mix phx.server >> ~/server.log 2>&1'
   ```

   Keep whatever the existing `ExecStart` does around `mix phx.server` (the toolchain activation, `MIX_ENV`, the log
   file): only `mix phx.server` becomes `elixir --name bezgelor@127.0.0.1 --cookie "$RELEASE_COOKIE" --erl
   "-kernel inet_dist_use_interface {127,0,0,1}" -S mix phx.server`.

3. `sudo systemctl daemon-reload && sudo systemctl restart bezgelor` (one restart, to start the named node). Check:
   `ss -ltnp | grep -E 'epmd|beam'` shows epmd (4369) and the node's distribution port on `127.0.0.1` only, and
   `deploy/bin/bezgelor-deploy-hot --dry-run` from a checkout reads the build.

**Security.** epmd and the distribution port listen on 127.0.0.1 only (`ERL_EPMD_ADDRESS`, `inet_dist_use_interface`),
so nothing outside the host can reach them whatever the firewall says; the deploy script connects from the server
itself over SSH. Whoever has the cookie can run any code as the server's account: the file is 0600, it is not in the
repository, and `--cookie` puts it on the node's command line, visible to other local accounts in `ps` (a dedicated
host or container has none). A production release already runs this way: `rel/env.sh.eex` and `rel/vm.args.eex`
bind distribution to loopback and the cookie comes from `RELEASE_COOKIE` or the release's `releases/COOKIE`. Setting
`RELEASE_COOKIE` in `/etc/bezgelor/<instance>.env` keeps it the same across builds.

The node name changes one visible thing: events record the node (`bezgelor@127.0.0.1` instead of `nonode@nohost`).
The deploy script's connection is a hidden node, so `Node.list/0` (used to kick a suspended account on other nodes)
stays empty.

## Static data at runtime

Can the static data (quests, creatures, public events, spells: the JSON under `apps/bezgelor_data/priv/data`) be
read again while the server runs? Not safely as it stands, so a data change needs a restart.

**How it is loaded.** Every file is read once. Most go into ETS when `BezgelorData.Store` starts (`init/1` creates
the tables, `load_all_data/0` fills them and builds the secondary indexes, the spawn enrichment with splines and the
achievement index). The rest are read on first use by the module that needs them and kept in `:persistent_term`
(`BezgelorData.Guesses` at start; `Housing`, `Paths`, `Loot`, `Instances`, `PublicEvent.Definitions`,
`Teleporters`, `DesignedSpawns`, the designed quest areas and calls, and others). Over forty modules also keep tables
derived from the Store's rows in `:persistent_term` (quest relations, the spline index, checklist indexes).
`hot_check.py` names the loader of a changed file; `grep -o '"[A-Za-z0-9_]*\.json"'
apps/bezgelor_data/lib/bezgelor_data/store.ex | sort -u` lists the Store's files.

**Why a reload is not safe today.**

* `BezgelorData.Store.reload/0` exists for development. It empties each table and fills it again, one table after
  another, so for seconds every reader sees missing rows: a zone would find no creature template, spell or quest.
* The derived tables (indexes, enrichment, the `:persistent_term` caches of other modules) would keep the old data.
* Running zones copy what they spawn: a zone reads its world's spawn definitions once when it starts, and its
  creatures carry their templates. New data would reach only zones started afterwards.
* Active quests keep their id and the progress of each objective by position; the definitions are read from the Store
  as events come in. A quest whose objectives changed would count progress against the wrong objective, and a removed
  quest leaves an id that resolves to nothing. Running public events hold the state they started with.

**Recommendation.** Keep RESTART for data changes now. The next step, for tables that are read on use and never
copied into process state (spell rows and effects, telegraphs, texts, items, vendor stock), is a per-table reload
that readers cannot observe half-done: insert the new rows over the old in one `:ets.insert/2` (atomic for the
list), then delete the keys that are gone, rebuild that table's indexes the same way, and clear the
`:persistent_term` caches derived from it; the classifier would then mark changes to those files as data-hot.
Spawns, splines, quests and objectives, public events and zones stay RESTART: running zones and players hold
copies or positions that a reload cannot fix.

## Open risks

* The state checks are heuristics: a handler that changes the *meaning* of an existing key (a list that becomes a
  map) is not detected. Read the `review` list.
* A process that holds a `fn` made by old code (in its state, or a `fn` stored in ETS) keeps the old version; after
  two hot loads of that module the `fn` fails. The loader refuses rather than kills, but a `fn` in ETS is not seen.
* On the testing server the checkout and `_build` are those of the running server: between `mix compile` and the load
  (seconds), a module not yet loaded loads from the new code, and a portal request makes Phoenix's code reloader drop
  the rebuilt modules (they load again on next use). `HotDeploy.dev` clears that reloader's list after its load.
* The build id on the testing server is read from git on first use; a hot load that fails after the checkout leaves
  the server running the old code from a newer checkout until it restarts (exit 4).
