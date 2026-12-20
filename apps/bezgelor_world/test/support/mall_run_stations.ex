defmodule BezgelorWorld.MallRunStations.Steps do
  @moduledoc false
  # Succeeds a step the test names, as a station's own test does for a step that is played elsewhere
  # (the Ferris Wheel's twenty captures carry a 4 s cooldown each). Called as
  # `trigger(zone, "Steps", :on_signal, [:succeed, {event, objective}])`.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.MallRunStations do
  @moduledoc """
  How the SuperMall's tests play the stations of a run. Definition 679's `run.finished` says which
  stations a run may draw, and a run draws `min(run.draw, length(run.finished))` of them in a random
  order; the tests that play a run follow what was drawn, so a station joining `finished` needs no
  edit of those tests. What a test cannot know without help is how to play a station, and that is
  this registry: **a station id => what plays it**.

  Each entry is a map:

    * `:name` - what the station is called in a failure message.
    * `:scripts` - the zone scripts the station needs besides the mall's map script
      (`{:map, [3094], Module, nil}` entries), so the zone the test starts has them.
    * `:win` - `fn zone, player, others -> :ok end` plays the station in a real zone, the way a
      player does (the walks, the uses, the kills), until the station is won. `player` is the one
      who plays and `others` are the other members of the group, who stand at every marker with
      them. The station's own first step is open when it is called.
    * `:lose` - only for a station with a time goal (`run.time_goals`): `fn {event, out} -> {event,
      out} end` plays the station in a `BezgelorWorld.PublicEvent` to the loss the game gives it
      (the time runs out) and then on to the step that lets the run go on, so the station is not
      won and the run is. A station without a time goal cannot be lost by time and has none.

  Leaving the zone and dying are not station-specific: the tests do them to the player directly.

  A station in `finished` without an entry makes `check!/1` fail with the message that says what
  to add: a station cannot join the draw without a way to win it (and to lose it, when it is timed)
  in a real zone.
  """
  import ExUnit.Assertions

  import BezgelorWorld.ScriptCase, only: [activity: 2, creatures_of: 4, eventually: 2, trigger: 4]
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}
  alias BezgelorWorld.Zone.Instance

  @event 679
  @mall 3094

  @path "apps/bezgelor_world/test/support/mall_run_stations.ex"

  # -- what a test asks ------------------------------------------------------------------

  @doc "The mall's world id."
  def mall, do: @mall

  @doc "The definition of the run, as the game loads it."
  def definition, do: Definitions.get(@event)

  @doc """
  The same definition with `run.finished` replaced: for a test that is about particular stations
  (their medal points, their order), not about whatever the pool holds today.
  """
  def with_finished(definition, finished), do: put_in(definition, [:run, :finished], finished)

  @doc "How many stations a run of `definition` draws: `min(run.draw, length(run.finished))`."
  def stations_in_run(definition) do
    run = definition.run
    min(run.draw || length(run.finished), length(run.finished))
  end

  @doc "What a member who won `won` stations and was there for the Main Event is paid, from `run.reward`."
  def pay(definition, won) do
    reward = definition.run.reward
    reward["station"] * won + reward["main_event"]
  end

  @doc "What a member who arrived for the Main Event is paid."
  def main_event_pay(definition), do: definition.run.reward["main_event"]

  @doc "The station ids a run of `definition` may draw."
  def finished(definition), do: definition.run.finished

  @doc "The station ids in the order the drawn run plays them (`drawn.stations`, `Run.draw/2`)."
  def drawn_ids(definition, drawn),
    do: for(group <- drawn.stations, do: Run.station_id(definition, group))

  @doc """
  A seed whose drawn run holds a station with a time goal (`run.time_goals`), with that station's
  id: the run a test needs to lose a station by time. Fails when no seed up to 2000 does.
  """
  def seed_with_timed_station(definition) do
    timed = timed_stations(definition)

    found =
      Enum.find_value(1..2_000, fn seed ->
        ids = drawn_ids(definition, Run.draw(definition, seed))

        case Enum.find(ids, &(&1 in timed)) do
          nil -> nil
          id -> {seed, id}
        end
      end)

    found ||
      flunk(
        "no seed up to 2000 draws a station with a time goal (time goals: #{inspect(timed)}, " <>
          "finished: #{inspect(finished(definition))})"
      )
  end

  @doc "The finished stations that are timed (`run.time_goals`)."
  def timed_stations(definition),
    do: Enum.filter(finished(definition), &(Run.time_goal(definition, &1) != nil))

  # -- the guard --------------------------------------------------------------------------

  @doc """
  Fails, naming each one, when a finished station has no player in the registry (or a timed one has
  no loss). Every test that plays a run calls it first.
  """
  def check!(definition \\ definition()) do
    missing = Enum.reject(finished(definition), &Map.has_key?(registry(), &1))

    if missing != [] do
      flunk(
        Enum.map_join(missing, "\n", fn id ->
          "add a player for station #{id} to MallRunStations (#{@path}): " <>
            "it is in the definition's `run.finished` and a run may draw it, but no test can win it " <>
            "in a real zone (an entry needs :name, :scripts and :win)"
        end)
      )
    end

    timeless =
      for id <- timed_stations(definition), not is_function(registry()[id][:lose], 1), do: id

    if timeless != [] do
      flunk(
        Enum.map_join(timeless, "\n", fn id ->
          "add a loss for station #{id} to MallRunStations (#{@path}): " <>
            "it has a time goal in `run.time_goals`, so a run can lose it, and no test can (a :lose entry)"
        end)
      )
    end

    :ok
  end

  @doc "The zone scripts a zone that plays runs of `definition` needs."
  def zone_scripts(extra \\ []) do
    check!()

    stations =
      for id <- finished(definition()), script <- registry()[id].scripts, uniq: true, do: script

    [{:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil}] ++
      stations ++ [{:map, [@mall], BezgelorWorld.MallRunStations.Steps, nil}] ++ extra
  end

  # -- playing in a zone ------------------------------------------------------------------

  @doc "The stations the zone's running run drew, in the order it plays them."
  def drawn_in_zone(zone) do
    finished = finished(definition())
    for [first | _] <- running(zone).run.sequence, first in finished, do: first
  end

  @doc "Plays station `id` to a win in `zone`."
  def win(zone, id, player, others \\ []) do
    check!()
    registry()[id].win.(zone, player, others)
  end

  @doc "Plays the stations the run drew, the first `count` of them (all by default), in the drawn order."
  def play_drawn(zone, player, others \\ [], count \\ :all) do
    ids = drawn_in_zone(zone)

    assert length(ids) == stations_in_run(definition()),
           "the run drew #{inspect(ids)}, not #{stations_in_run(definition())} stations"

    assert ids -- finished(definition()) == [], "the run drew a station that is not finished"
    assert ids == Enum.uniq(ids), "the run drew a station twice: #{inspect(ids)}"

    ids = if count == :all, do: ids, else: Enum.take(ids, count)
    for id <- ids, do: win(zone, id, player, others)
    ids
  end

  # -- playing in an event (no zone) ------------------------------------------------------

  @doc """
  Loses the timed station `id` in an event that has played the steps before it: `{event, out}` in,
  `{event, out}` out. The steps of the stations drawn before it are the caller's.
  """
  def lose({_e, _out} = acc, id) do
    check!()
    registry()[id].lose.(acc)
  end

  # -- the registry -----------------------------------------------------------------------

  @doc "The registry: station id => what plays it."
  def registry do
    %{
      # The Bargain Basement: the gather in front of the store, then forty plushies, each used
      # where it stands (a plushie shies from a shopper, so the player goes to each one in turn).
      4609 => %{
        name: "Bargain Basement",
        scripts: [],
        win: &win_bargain/3,
        lose: &lose_bargain/1
      },
      # The Ferris Wheel Heights: the gather at its marker opens the station's objectives; the
      # capture step is named to the zone (the captures are played in the station's own test).
      4567 => %{
        name: "Ferris Wheel Heights",
        scripts: [{:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil}],
        win: &win_ferris/3
      },
      # The Chain Store: the gather in its volume opens the store; the fourteen trinkets are used where
      # they stand, while the chains sweep the room. It has a five-minute goal, so it can be lost by time.
      4615 => %{
        name: "Chain Store",
        scripts: [{:map, [@mall], BezgelorWorld.Scripts.Winterfest.ChainStore, nil}],
        win: &win_chain/3,
        lose: &lose_chain/1
      }
    }
  end

  @bargain_gather 4609
  @bargain_marker 49_199
  @plushies 4485
  @plushie 68_341
  @four_minutes 4608

  @chain_gather 4615
  @chain_marker 49_273
  @chain_station 4479
  @chain_timer 4539
  @trinket 68_214

  @ferris_gather 4567
  @ferris_marker 49_035
  @ferris_captures 4566

  defp win_bargain(zone, player, others) do
    await_status(zone, @bargain_gather, :active)
    gather(zone, [player | others], wl(@bargain_marker))
    await_status(zone, @bargain_gather, :succeeded)
    await_status(zone, @plushies, :active)

    plushies = alive(zone, @plushie)
    assert length(plushies) >= 40, "only #{length(plushies)} Golden Plushies stand in the store"

    for unit <- Enum.take(plushies, 40) do
      move(zone, player, unit.entity.position)
      Instance.activate_unit(zone, player, unit.entity.guid, :plain)
    end

    await_status(zone, @plushies, :succeeded, 15_000)

    assert status(zone, @four_minutes) == :succeeded,
           "the four minutes were not met: #{inspect(running(zone))}"

    :ok
  end

  # The Bargain Basement run out of time as the game plays it: the gather is done, the four
  # minutes fail, and the station's script then succeeds the count (4485) so the run can go on.
  defp lose_bargain({e, out}) do
    {e, out} = step({e, out}, @bargain_gather)
    {e, o} = PublicEvent.fail(e, @four_minutes, 15)
    step({e, out ++ o}, @plushies)
  end

  defp win_ferris(zone, player, others) do
    await_status(zone, @ferris_gather, :active)
    gather(zone, [player | others], wl(@ferris_marker))
    await_status(zone, @ferris_gather, :succeeded)
    await_status(zone, @ferris_captures, :active)

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_captures}])
    await_status(zone, @ferris_captures, :succeeded)
    :ok
  end

  defp win_chain(zone, player, others) do
    await_status(zone, @chain_gather, :active)
    gather(zone, [player | others], wl(@chain_marker))
    await_status(zone, @chain_gather, :succeeded)
    await_status(zone, @chain_station, :active)

    trinkets = zone |> alive(@trinket) |> Enum.take(14)
    assert length(trinkets) == 14, "only #{length(trinkets)} trinkets stand in the store"

    for {unit, n} <- Enum.with_index(trinkets, 1), do: use_trinket(zone, player, unit, n, 3)

    await_status(zone, @chain_station, :succeeded, 15_000)
    :ok
  end

  # A catch can interrupt a collect under way: the member goes back to the trinket and collects it again.
  defp use_trinket(zone, _player, _unit, n, 0),
    do: flunk("trinket #{n} did not count: #{inspect(running(zone))}")

  defp use_trinket(zone, player, unit, n, tries) do
    move(zone, player, unit.entity.position)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast)

    if eventually(fn -> count(zone, @chain_station) == n end, 4_000),
      do: :ok,
      else: use_trinket(zone, player, unit, n, tries - 1)
  end

  # The Chain Store run out of time as the game plays it: the gather is done, the five minutes fail, and
  # the station's script then succeeds the count (4479) so the run can go on, not won.
  defp lose_chain({e, out}) do
    {e, out} = step({e, out}, @chain_gather)
    {e, o} = PublicEvent.fail(e, @chain_timer, 15)
    step({e, out ++ o}, @chain_station)
  end

  # -- small helpers (the tests' own, in one place) ----------------------------------------

  defp step({e, out}, id) do
    {e, o} = PublicEvent.succeed(e, id, 10)
    {e, out ++ o}
  end

  defp gather(zone, players, position), do: for(p <- players, do: move(zone, p, position))

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp count(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:count]
    end
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end
end
