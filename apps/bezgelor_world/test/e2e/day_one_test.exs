defmodule BezgelorWorld.E2E.DayOneTest do
  @moduledoc """
  "Day one" (master plan, Wave B exit criterion): a new character of a class
  is created through the real protocol and plays from its starting zone,
  headless (`BezgelorWorld.DayOne.Bot` on `BezgelorWorld.TestClient`, every
  server packet checked by the client's parser), towards level 15 with quests,
  loot, events and paths. The run writes a report (JSON and markdown) of the
  quests completed, the levels reached and every blocker found.

  Slow (tens of minutes per class): tagged `:day_one`, excluded by default.

      cd apps/bezgelor_world
      LIMIT_HEAVY=1 ../../scripts/limited.sh mix test test/e2e/day_one_test.exs --include day_one

  Environment (all optional):

    * `DAY_ONE_CLASSES` - comma list of warrior, engineer, esper, medic,
      stalker, spellslinger (default `warrior`)
    * `DAY_ONE_MODES` - comma list of `strict` (no GM shortcuts but
      `!teleport`) and `fast` (GM experience when content runs out); default `fast`
    * `DAY_ONE_FACTION` - `exile` (default) or `dominion`
    * `DAY_ONE_PATH` - the character path of the sequential lanes: `soldier` (default), `settler`, `scientist`,
      `explorer` (or 0..3); a `DAY_ONE_LANES` entry takes its own with a last field `path=settler`
    * `DAY_ONE_RACE` - `human` (default: Human/Cassian), `granok`, `aurin`, `mordesh`,
      `draken`, `mechari` or `chua`; the race decides the Veteran starting zone
      (Exile Human/Granok Northern Wilds, Aurin/Mordesh Everstar Grove; Dominion Cassian/Mechari
      Levian Bay, Draken/Chua Crimson Isle)
    * `DAY_ONE_WORLDS` - comma list of world ids to play through instead of the defaults
    * `DAY_ONE_WALK_TRACE` - path to a new JSONL file for offline collision checks.
      Each line covers one walk in a single world and instance. Interrupted walks
      are marked unknown. All lanes share the file.
    * `DAY_ONE_START` - `veteran` (default: the faction's level 3 start on
      Nexus; the New Player Experience is being built separately) or `novice`
      (the New Player Experience, world 3460, recorded as a blocker when it
      can't be played)
    * `DAY_ONE_TARGET_LEVEL` (15), `DAY_ONE_TIME_BUDGET` (seconds per run,
      2400: a run stops within a minute of it, so one class and mode fits the
      shared host's 60-minute heavy-job limit)
    * `DAY_ONE_START_AT` - a scenario instead of a whole day: `world:x,y,z:level`
      (fast mode: the character is levelled and teleported there), with
      `DAY_ONE_ONLY_QUESTS` (comma list of quest ids to take) and
      `DAY_ONE_STOP_AFTER` (comma list; the run ends when these are completed),
      or alone, in strict mode too: a free levelling run from that level and place (a segment of a lane;
      the level is set by one GM command at the start, the rest of the run is strict),
      e.g. Support Training: Tanking at Tremor Ridge:
      `DAY_ONE_START_AT=51:3722,-1022,-4636:8 DAY_ONE_ONLY_QUESTS=10070 DAY_ONE_STOP_AFTER=10070`
    * `DAY_ONE_GRIND` - with `DAY_ONE_START_AT` and a time budget: no quests; fight
      the creatures within this many levels of the character around the start point
      (class against class on equal ground; the report's `fights` list is the measurement)
    * `DAY_ONE_CSI` - `0` to leave ClientSideInteraction windows (rescues, keypads, yes/no
      prompts opened by using a unit) unanswered, as the bots before 2026-10-14 did; default:
      the bot answers success
    * `DAY_ONE_TRACE` - `1` to note our spell traffic (start, go, finish, interrupts, refusals) with times
    * `DAY_ONE_PATH_INTERLEAVE` - `turnin` or a whole number N: after each quest turn-in (`turnin`) or every N
      turn-ins, the bot tries one open path mission of the zone it is in (a bounded time slice,
      `DAY_ONE_PATH_SLICE` seconds, default 300), then goes back to questing. Off by default: a level-capped run
      then never tries a path mission. Counted in the report as `path_interleave_fired` / `path_interleave_none`
      and the usual `path_missions_*`; use with `DAY_ONE_PATH`
    * `DAY_ONE_TAXI` - `0` to travel on foot only; by default the bot rides a flight-path taxi when it saves
      time over walking (its route is bought from a vendor, as a player does)
    * `DAY_ONE_WEAR` - a scenario starts with every worn item at this durability percent (the repair trip)
    * `DAY_ONE_BOT` - `basic` for the first bot (every slotted ability in turn, no
      resting between fights, no repairs); default: the bot that rests, heals and repairs
    * `DAY_ONE_TIME_SCALE` - `n` (default 1, off) runs the waits that exist only to pass time n
      times faster: creature respawns and the period a used quest unit stays used, so `10` gives
      10x respawns (a 300 s respawn is 30 s). Cast times, combat, cooldowns and regeneration are
      never scaled. TEST BUILDS ONLY (`BezgelorCore.TimeScale`; dev and release builds ignore it).
      For drills and bug-hunting only: a scaled run is never a confirming release run and never
      goes on the levelling pages. The report's config records the factor as `time_scale`.
    * `DAY_ONE_GEAR` - `levelling` (default) or `overkill`. Two different questions. `levelling`: the
      character plays with the gear the game gives it; a death is a result, and only this mode says
      whether a quest is doable at its level. `overkill`: for "can this quest or mechanic be done at
      all": the character is made unkillable (BaseHealth and health 50 000 000) and strong (Assault and
      Support Rating times 10) through the zone's state for the player (`BezgelorWorld.DayOne.Gear`),
      and nothing the quest asks of the player is skipped or granted. An overkill run says nothing
      about difficulty and never goes on the levelling pages. The report's config records it as `gear`.
    * `DAY_ONE_REPORT_DIR` (default `tmp/day_one` under the umbrella root)
    * `DAY_ONE_ORACLE` - `0` to skip the client parser (faster; default on
      when the client is installed)
    * `DAY_ONE_PARALLEL` - `1` to run the bots of `DAY_ONE_LANES` (`faction/class/race[/mode]`,
      comma list, e.g. `exile/warrior/human,dominion/engineer/human,exile/esper/aurin`) as
      concurrent bots in this one test process, on one server. Each lane writes
      `<faction>-<race>-<class>-<mode>` report and progress files. Off by default; the
      sequential names and order are unchanged. The lanes are isolated
      (`BezgelorWorld.DayOne.Lanes`): a lane that cannot be created (no veteran creation row for its class
      and race) or whose bot crashes writes its own failure report and progress file (result `error`)
      and the other bots go on; each bot's blockers carry only its own server log lines
      (`BezgelorWorld.DayOne.LogCapture`). The test fails at the end if any lane failed
      A lane entry may add `/FROM-TO/world:x,y,z:level`, a segment: that bot starts there at that level and
      plays to level TO (its own `DAY_ONE_TARGET_LEVEL`), and its files are `<...>-<mode>-FROM-TO`; a list with
      a segment is separated by `|` (the start has commas in it)
    * `DAY_ONE_KILL` - with `DAY_ONE_PARALLEL=1`: `<report file base>@<seconds>` (for example
      `exile-aurin-esper-strict@600`): that lane's bot is killed that many seconds after it started. An
      isolation drill: the lane fails alone, with its own failure report, and the other bots go on
    * `DAY_ONE_STAGGER` - with `DAY_ONE_PARALLEL=1`: seconds between the starts of the bots (the n-th lane
      waits n times this; default 20), so bots that start in one zone do not share the first fights. Each
      bot's time budget starts when it does
    * `DAY_ONE_MEMLOG` - a file to write memory samples to every 10 s (see
      `BezgelorWorld.DayOne.MemSampler`)
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorCore.TimeScale
  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.{Bot, DbStats, Gear, Lanes, LogCapture, MemSampler, PathInterleave, Report}
  alias BezgelorWorld.DayOne.WalkTrace

  @moduletag :day_one
  @moduletag :database
  @moduletag timeout: :infinity

  @classes %{"warrior" => 1, "engineer" => 2, "esper" => 3, "medic" => 4, "stalker" => 5, "spellslinger" => 7}
  @factions %{"exile" => 167, "dominion" => 166}
  # CharacterCreationStart: Novice (PreTutorial) and Nexus (Veteran).
  @starts %{"novice" => 4, "veteran" => 3}
  @races %{"human" => 1, "granok" => 3, "aurin" => 4, "draken" => 5, "mechari" => 12, "chua" => 13, "mordesh" => 16}
  # The world a faction levels through after its start zone: Exile Alizar
  # (51: Algoroc, Celestion, Thayd, Galeras); Dominion the Eastern continent
  # (22: Deradune, Ellevar, Auroria, Illium). The start zone's world comes
  # first, from the race (BezgelorCore.Zone.veteran_start/2).
  @levelling_worlds %{167 => 51, 166 => 22}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_day_one_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_day_one_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_day_one_listener)}
  end

  setup do
    # One sandbox owner for the whole run, shared with the server's processes,
    # and not timed out (a run takes much longer than the default 2 minutes).
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    # As a live server: quests, paths, progress and abilities in the database;
    # class passives on entry; GM commands (the bot uses !teleport for travel,
    # and fast mode its experience shortcuts).
    saved =
      for key <- [:quest_store, :path_store, :progress_store, :duel_store, :ability_store, :innate_passives, :gm_commands_for_all],
          do: {key, Application.fetch_env(:bezgelor_world, key)}

    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
    Application.put_env(:bezgelor_world, :path_store, BezgelorWorld.Path.DbStore)
    Application.put_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.DbStore)
    Application.put_env(:bezgelor_world, :duel_store, BezgelorWorld.Duel.DbStore)
    Application.put_env(:bezgelor_world, :ability_store, :db)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    previous_level = LogCapture.attach()

    # DAY_ONE_TIME_SCALE: the test-only time scale for this run (1 is off), restored after it.
    previous_scale = TimeScale.factor()

    scale =
      case TimeScale.parse(System.get_env("DAY_ONE_TIME_SCALE", "1")) do
        {:ok, n} -> n
        :error -> raise ArgumentError, "DAY_ONE_TIME_SCALE must be a number of at least 1"
      end

    TimeScale.put_factor!(scale)

    # DAY_ONE_MEMLOG=<file>: memory samples every 10 s (BezgelorWorld.DayOne.MemSampler).
    case System.get_env("DAY_ONE_MEMLOG") do
      nil ->
        :ok

      path ->
        DbStats.attach()
        sampler = MemSampler.start(path)

        on_exit(fn ->
          Process.exit(sampler, :kill)
          DbStats.detach()
        end)
    end

    # Characters are created in the configured realm (CharacterCreateHandler).
    realm = ensure_realm()
    saved_realm = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    on_exit(fn ->
      LogCapture.detach(previous_level)
      TimeScale.put_factor!(previous_scale)

      case saved_realm do
        {:ok, v} -> Application.put_env(:bezgelor_realm, :realm_id, v)
        :error -> Application.delete_env(:bezgelor_realm, :realm_id)
      end

      for {key, value} <- saved do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  test "day one: new characters level through their starting zones", ctx do
    WalkTrace.with_output(System.get_env("DAY_ONE_WALK_TRACE"), &run_day_one(ctx, &1))
  end

  defp run_day_one(ctx, walk_trace) do
    classes = env_list("DAY_ONE_CLASSES", "warrior")
    modes = env_list("DAY_ONE_MODES", "fast")
    faction_name = System.get_env("DAY_ONE_FACTION", "exile")
    race_name = System.get_env("DAY_ONE_RACE", "human")
    start = Map.fetch!(@starts, System.get_env("DAY_ONE_START", "veteran"))
    target = String.to_integer(System.get_env("DAY_ONE_TARGET_LEVEL", "15"))
    budget = String.to_integer(System.get_env("DAY_ONE_TIME_BUDGET", "2400"))
    dir = System.get_env("DAY_ONE_REPORT_DIR", Path.expand("../../../../tmp/day_one", __DIR__))
    oracle = System.get_env("DAY_ONE_ORACLE", "1") != "0"
    # DAY_ONE_PARALLEL=1: every lane (faction, class, race, mode) is a bot in this test process,
    # on the one server. Off, the lanes are the classes times the modes, one after another.
    parallel? = System.get_env("DAY_ONE_PARALLEL") == "1"

    gear =
      case Gear.parse(System.get_env("DAY_ONE_GEAR")) do
        {:ok, gear} -> gear
        :error -> raise ArgumentError, "DAY_ONE_GEAR must be levelling or overkill"
      end

    lanes =
      if parallel? do
        parallel_lanes(modes)
      else
        for class_name <- classes,
            mode <- modes,
            do: Map.merge(%{class_name: class_name, mode: mode, faction_name: faction_name, race_name: race_name}, sequential_path())
      end

    # Report and progress files: the sequential names are unchanged; a parallel lane adds its faction and race.
    file_name = fn lane ->
      if parallel?, do: Lanes.name(lane), else: "#{lane.class_name}-#{lane.mode}"
    end

    # prepare: the lane's creation row, account and bot config. It raises (or fails) for a lane that cannot be
    # created, so a parallel run records that lane's failure and starts the others.
    prepare = fn lane ->
      %{class_name: class_name, mode: mode} = lane
      faction = Map.fetch!(@factions, lane.faction_name)
      race_name = lane.race_name
      wanted_race = Map.fetch!(@races, race_name)
      name = file_name.(lane)
      class = Map.fetch!(@classes, class_name)
      {creation_id, race} = creation!(class, faction, start, wanted_race)

      worlds =
        case System.get_env("DAY_ONE_WORLDS") do
          nil ->
            # The Novice start plays the New Player Experience (world 3460) first.
            npe = if start == 4, do: [3460], else: []
            Enum.uniq(npe ++ [BezgelorCore.Zone.veteran_start(faction, race).world_id, Map.fetch!(@levelling_worlds, faction)])
          text -> text |> String.split(",", trim: true) |> Enum.map(&(&1 |> String.trim() |> String.to_integer()))
        end

      email = "dayone#{System.unique_integer([:positive])}@test.com"
      {:ok, account} = Accounts.create_account(email, "password123")
      session_key = :crypto.strong_rand_bytes(16)
      {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
      _ = Repo

      config = %{
        port: ctx.port,
        account: account,
        email: email,
        session_key: session_key,
        creation_id: creation_id,
        class: class,
        class_name: class_name,
        race: race,
        race_name: race_name,
        faction: faction,
        faction_name: if(faction == 167, do: "Exile", else: "Dominion"),
        start: start,
        path: lane[:path] || 0,
        mode: Map.fetch!(%{"strict" => :strict, "fast" => :fast}, mode),
        target_level: lane[:target] || target,
        time_budget_s: budget,
        worlds: worlds,
        oracle: oracle,
        progress_file: Path.join(dir, "#{name}.progress.json")
      }

      # DAY_ONE_BOT=basic: the first bot (every ability in turn, no resting or repairs).
      config = Map.put(config, :bot, if(System.get_env("DAY_ONE_BOT") == "basic", do: :basic, else: :v2))
      config = Map.put(config, :bot_revision, BezgelorWorld.DayOne.Bot.revision())
      config = Map.put(config, :time_scale, TimeScale.factor())
      config = Map.put(config, :gear, gear)
      config = Map.merge(config, scenario())
      # A segment of a pack (`/FROM-TO/world:x,y,z:level` in its DAY_ONE_LANES entry) starts at its own place and level.
      config = if lane[:start_at], do: Map.put(config, :start_at, lane.start_at), else: config
      # DAY_ONE_CSI=0: leave ClientSideInteraction windows unanswered (the first bots did).
      config = if System.get_env("DAY_ONE_CSI") == "0", do: Map.put(config, :csi, false), else: config
      config = if System.get_env("DAY_ONE_TRACE"), do: Map.put(config, :trace, true), else: config
      # DAY_ONE_TAXI=0: travel on foot only (no flight-path taxis; the bot takes them by default).
      config = Map.put(config, :taxis, System.get_env("DAY_ONE_TAXI") != "0")
      config = Map.merge(config, path_interleave())
      config = if wear = System.get_env("DAY_ONE_WEAR"), do: Map.put(config, :wear, String.to_integer(wear)), else: config

      config
    end

    play = fn lane, config ->
      %{class_name: class_name, mode: mode} = lane
      name = file_name.(lane)
      # DAY_ONE_KILL=<file base>@<seconds>: an isolation drill, this lane's bot is killed after that long.
      if seconds = Lanes.kill_after(System.get_env("DAY_ONE_KILL"), name), do: Lanes.kill_me_after(seconds)

      report =
        try do
          Bot.run(config, walk_trace)
        rescue
          e -> IO.puts(Exception.format(:error, e, __STACKTRACE__)); reraise e, __STACKTRACE__
        end

      {json, md} = Report.write(report, Path.join(dir, name))
      IO.puts("\n[day one] #{class_name} #{mode}: level #{report.character[:level]}, #{map_size(report.quests)} quests seen, #{length(report.blockers)} blockers, #{report.runtime_s} s -> #{md}, #{json}")
      report
    end

    # Parallel: every lane is isolated (BezgelorWorld.DayOne.Lanes): a lane that cannot be created or whose bot
    # crashes writes its own failure report and the others go on. The bots start DAY_ONE_STAGGER seconds apart.
    results =
      if parallel? do
        {stagger, _} = Float.parse(System.get_env("DAY_ONE_STAGGER", "20"))
        Lanes.run_all(lanes, prepare, play, dir: dir, stagger_s: stagger)
      else
        for lane <- lanes do
          %{lane: lane, name: file_name.(lane), status: :ok, report: play.(lane, prepare.(lane)), error: nil}
        end
      end

    if snapshot = DbStats.snapshot(), do: IO.puts("[day one] database: #{inspect(snapshot)}")

    failed = for %{status: :error} = r <- results, do: "#{r.name}: #{r.error}"
    assert failed == [], "lanes that could not run (the others were played and reported):\n" <> Enum.join(failed, "\n")

    for %{report: report} <- results do
      # The run itself must get going: a character, a world, a quest.
      assert report.character[:id], "no character was created"
      refute Enum.any?(report.blockers, &(&1.kind == :crash)), "the run crashed: #{inspect(Enum.find(report.blockers, &(&1.kind == :crash)))}"
    end
  end


  # DAY_ONE_START_AT, DAY_ONE_ONLY_QUESTS, DAY_ONE_STOP_AFTER: one mechanic under test.
  defp scenario do
    ids = fn name -> name |> System.get_env("") |> String.split(",", trim: true) |> Enum.map(&String.to_integer(String.trim(&1))) end

    start_at =
      case System.get_env("DAY_ONE_START_AT") do
        nil ->
          %{}

        text ->
          [world, xyz, level] = String.split(text, ":")
          [x, y, z] = xyz |> String.split(",") |> Enum.map(&(&1 |> String.trim() |> Float.parse() |> elem(0)))
          %{start_at: {String.to_integer(world), {x, y, z}, String.to_integer(level)}}
      end

    only = if ids.("DAY_ONE_ONLY_QUESTS") == [], do: %{}, else: %{only_quests: ids.("DAY_ONE_ONLY_QUESTS")}
    stop = if ids.("DAY_ONE_STOP_AFTER") == [], do: %{}, else: %{stop_after: ids.("DAY_ONE_STOP_AFTER")}
    # DAY_ONE_GRIND=<level spread> (with DAY_ONE_START_AT and DAY_ONE_TIME_BUDGET): no quests,
    # fight creatures within that many levels of the character around the start point.
    grind =
      case System.get_env("DAY_ONE_GRIND") do
        nil -> %{}
        spread -> %{grind: %{spread: String.to_integer(spread), anchor: nil}}
      end

    start_at |> Map.merge(only) |> Map.merge(stop) |> Map.merge(grind)
  end

  defp env_list(name, default), do: name |> System.get_env(default) |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

  # DAY_ONE_PATH_INTERLEAVE (turnin or N) and DAY_ONE_PATH_SLICE (seconds): the path interleave; nothing when unset.
  defp path_interleave do
    case PathInterleave.parse(System.get_env("DAY_ONE_PATH_INTERLEAVE")) do
      {:ok, nil} ->
        %{}

      {:ok, n} ->
        slice = System.get_env("DAY_ONE_PATH_SLICE")
        %{path_interleave: n} |> Map.merge(if slice, do: %{path_slice_s: String.to_integer(slice)}, else: %{})

      :error ->
        raise ArgumentError, "DAY_ONE_PATH_INTERLEAVE must be turnin or a whole number of turn-ins (1 or more)"
    end
  end

  # DAY_ONE_PATH (soldier, settler, scientist, explorer or 0..3): the character path of the sequential lanes.
  defp sequential_path do
    case System.get_env("DAY_ONE_PATH") do
      nil ->
        %{}

      text ->
        case Lanes.parse_path(text) do
          {:ok, n} -> %{path: n}
          :error -> raise ArgumentError, "DAY_ONE_PATH must be soldier, settler, scientist, explorer or 0..3"
        end
    end
  end

  # DAY_ONE_LANES=faction/class/race[/mode][/path=NAME],... with DAY_ONE_PARALLEL=1: one bot per lane.
  defp parallel_lanes(modes) do
    case Lanes.parse(System.get_env("DAY_ONE_LANES"), hd(modes)) do
      {:ok, lanes} -> lanes
      {:error, message} -> flunk(message)
    end
  end

  # A CharacterCreation row for the class, faction and start (sex 0, the wanted race); raises when there is none.
  defp creation!(class, faction, start, wanted_race) do
    case Lanes.pick_creation(BezgelorData.Store.list(:character_creations), class, faction, start, wanted_race) do
      {:ok, found} -> found
      {:error, message} -> raise message
    end
  end
end
