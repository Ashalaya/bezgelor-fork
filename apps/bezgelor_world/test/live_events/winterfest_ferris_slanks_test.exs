defmodule BezgelorWorld.LiveEvents.WinterfestFerrisSlanksTest.Steps do
  @moduledoc false
  # Plays the steps before the Ferris Wheel gather, as a group would: the test names a step and the
  # zone succeeds it (`{:public_event, :succeed, ...}`), so the run moves on to the station.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestFerrisSlanksTest do
  @moduledoc """
  The slanks of the Ferris Wheel Heights (SuperMall in the Sky, public event 679, world 3094), as retail
  played them (`winterfest-stations-recordings.md`, Ferris Wheel Heights): the Festive Slanks wander about
  the streets, and a destroyed nest lets its Nest Slanks run out. Before a nest is destroyed no Nest Slank
  stands in the world (`BezgelorWorld.Scripts.Winterfest.FerrisSlanks`).

  The nest's slank count is the script's own choice (the client's rows give none), so the tests read it from
  the script.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.Scripts.Winterfest.FerrisSlanks
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197

  @gather 4567
  @gather_marker 49_035
  @captures 4566
  @nests 4488
  @mall_slank 4489

  @throw 77_191
  @festive 68_121
  @nest_slank 72_562
  @nest_units [68_124, 68_140, 68_141]

  defp run_view(zone) do
    case running(zone) do
      nil -> nil
      e -> e[:run]
    end
  end

  # Succeed the steps the drawn run plays before the Ferris Wheel gather. The station is drawn with
  # the others and the run plays it in its drawn place, after whatever it drew before: the gather
  # opens only when its step comes, so a test that wants it open plays what came first.
  defp play_steps_before_gather(zone) do
    steps =
      zone
      |> run_view()
      |> Map.fetch!(:sequence)
      |> Enum.take_while(&(@gather not in &1))

    for step <- steps, id <- step do
      assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, id}])

      assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, id)) end, 5_000) ||
               flunk("step #{id} before the gather is #{inspect(objective(zone, id))}")
    end

    _ = Instance.info(zone)
    :ok
  end

  # The definition the zone runs. The station is drawn by chance among the finished stations once
  # more than `run.draw` of them are finished, and this test is about the Ferris Wheel, so it
  # takes the real definition with `run.finished` led by this station: it is drawn in every run, with
  # up to `run.draw - 1` of the others (their steps are succeeded by name, as before the gather).
  defp definition do
    real = BezgelorWorld.PublicEvent.Definitions.get(@event)
    others = Enum.take(real.run.finished -- [@gather], real.run.draw - 1)
    BezgelorWorld.MallRunStations.with_finished(real, [@gather | others])
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_401,
      public_events: [definition()],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisSlanks, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestFerrisSlanksTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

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

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp on(zone, id), do: objective(zone, id).count

  defp unit(zone, creature_id) do
    [unit | _] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    unit
  end

  # How many live units of a Creature2 id stand in the zone.
  defp count(zone, creature_id),
    do: length(creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0))

  # A player who has gathered at the Ferris Wheel Heights: the station's three objectives are open.
  # The station's gather is a step of the run, so the run plays whatever it drew before it first
  # (`play_steps_before_gather/1`); then it is the step open on the tracker, and walking to its
  # marker completes it.
  defp at_the_ferris_wheel do
    zone = zone()
    player = enter(zone, connection(), position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the greeting did not complete: #{inspect(objective(zone, @greeter))}")

    # The greeting done, the run plays its stations in the drawn order: the first drawn station's
    # first step opens, and the other station's waits. The Ferris Wheel Heights is a station like
    # the Bargain Basement, so its gather is open now only if this run drew it first.
    stations = run_view(zone).stations
    assert length(stations) == BezgelorWorld.MallRunStations.stations_in_run(definition())
    [first | rest] = stations
    first_step = first |> List.flatten() |> List.first()

    assert eventually(fn -> match?(%{status: :active}, objective(zone, first_step)) end, 5_000) ||
             flunk("the first station did not open: #{inspect(objective(zone, first_step))}")

    for group <- rest do
      waiting = group |> List.flatten() |> List.first()

      assert %{status: :inactive} = objective(zone, waiting),
             "station #{waiting} opened before its turn: #{inspect(objective(zone, waiting))}"
    end

    # (the gather does not open with the run: it waits its turn in the drawn order, and a group
    # plays what was drawn before it)
    if first_step != @gather do
      assert %{status: :inactive} = objective(zone, @gather)
      play_steps_before_gather(zone)
    end

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    move(zone, player, wl(@gather_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    for id <- [@captures, @nests, @mall_slank] do
      assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 5_000) ||
               flunk("objective #{id} is #{inspect(objective(zone, id))}, not active")
    end

    {zone, player}
  end

  # A player who has gathered at the Ferris Wheel Heights: the station's three objectives are open.
  # The station's gather is a step of the run, so the run plays whatever it drew before it first
  # (`play_steps_before_gather/1`); then it is the step open on the tracker, and walking to its
  # marker completes it.
  defp at_the_ferris_wheel do
    zone = zone()
    player = enter(zone, connection(), position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the greeting did not complete: #{inspect(objective(zone, @greeter))}")

    # The greeting done, the run plays its stations in the drawn order: the first drawn station's
    # first step opens, and the other station's waits. The Ferris Wheel Heights is a station like
    # the Bargain Basement, so its gather is open now only if this run drew it first.
    stations = run_view(zone).stations
    assert length(stations) == BezgelorWorld.MallRunStations.stations_in_run(definition())
    [first | rest] = stations
    first_step = first |> List.flatten() |> List.first()

    assert eventually(fn -> match?(%{status: :active}, objective(zone, first_step)) end, 5_000) ||
             flunk("the first station did not open: #{inspect(objective(zone, first_step))}")

    for group <- rest do
      waiting = group |> List.flatten() |> List.first()

      assert %{status: :inactive} = objective(zone, waiting),
             "station #{waiting} opened before its turn: #{inspect(objective(zone, waiting))}"
    end

    # (the gather does not open with the run: it waits its turn in the drawn order, and a group
    # plays what was drawn before it)
    if first_step != @gather do
      assert %{status: :inactive} = objective(zone, @gather)
      play_steps_before_gather(zone)
    end

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    move(zone, player, wl(@gather_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    for id <- [@captures, @nests, @mall_slank] do
      assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 5_000) ||
               flunk("objective #{id} is #{inspect(objective(zone, id))}, not active")
    end

    {zone, player}
  end

  # Use the station's ability on `unit` until objective `id` counts one more. The throw carries a
  # 4 s cooldown of its own and every press waits on the global cooldown, so a capture that
  # follows another is pressed again, as a player waits the cooldowns out.
  defp capture(zone, player, unit, spell4_id, id, tries \\ 20) do
    move(zone, player, unit.entity.position)
    _ = Instance.info(zone)
    press(zone, player, unit, spell4_id, id, on(zone, id), tries)
  end

  defp press(zone, player, unit, spell4_id, id, before, tries) do
    Instance.cast_objective_ability(zone, player, %{
      spell4_id: spell4_id,
      target_id: unit.entity.guid,
      client_cast_id: 100 + tries
    })

    cond do
      eventually(fn -> on(zone, id) != before end, 2_000) ->
        assert on(zone, id) == before + 1,
               "objective #{id} counted more than once: #{inspect(objective(zone, id))}"

        :ok

      tries > 1 ->
        Process.sleep(400)
        press(zone, player, unit, spell4_id, id, before, tries - 1)

      true ->
        flunk("objective #{id} never counted the use: #{inspect(objective(zone, id))}")
    end
  end

  defp positions(zone, creature_id),
    do:
      Map.new(
        creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0),
        &{&1.entity.guid, &1.entity.position}
      )

  defp moved(before, after_),
    do: Enum.count(after_, fn {guid, at} -> Map.get(before, guid, at) != at end)

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  defp press_nest(zone, player, nest) do
    move(zone, player, nest.entity.position)
    _ = Instance.info(zone)
    Instance.activate_unit(zone, player, nest.entity.guid)
  end

  defp nest_units(zone),
    do: Enum.flat_map(@nest_units, &creatures_of(zone, &1, {0.0, 0.0, 0.0}, 100_000.0))

  test "no Nest Slank stands in the mall before a nest is destroyed, and the Festive Slanks and the nests do" do
    zone = zone()
    _ = Instance.info(zone)

    assert count(zone, @nest_slank) == 0,
           "#{count(zone, @nest_slank)} Nest Slanks stand in the mall from the start; only a destroyed nest lets them out"

    assert count(zone, @festive) == 24
    assert length(nest_units(zone)) == 14
    assert count(zone, 68_123) == 1
  end

  test "the station's opening does not put Nest Slanks out either; the Festive Slanks walk about" do
    {zone, _player} = at_the_ferris_wheel()

    assert count(zone, @nest_slank) == 0,
           "#{count(zone, @nest_slank)} Nest Slanks stand at the open station before any nest is destroyed"

    start = positions(zone, @festive)

    assert eventually(fn -> moved(start, positions(zone, @festive)) >= 12 end, 15_000) ||
             flunk(
               "the Festive Slanks stand still: #{moved(start, positions(zone, @festive))} of #{map_size(start)} changed position in 15 s"
             )

    # And they keep walking: later again, they are not where they were a moment ago.
    mid = positions(zone, @festive)

    assert eventually(fn -> moved(mid, positions(zone, @festive)) >= 12 end, 15_000) ||
             flunk("the Festive Slanks walked once and stopped")

    assert script_errors(zone) == []
  end

  test "a destroyed nest lets its Nest Slanks out at the nest, once, and they run out and can be caught" do
    {zone, player} = at_the_ferris_wheel()
    per_nest = FerrisSlanks.per_nest()

    nest = zone |> nest_units() |> hd()
    home = nest.entity.position
    press_nest(zone, player, nest)

    assert eventually(fn -> count(zone, @nest_slank) == per_nest end, 5_000) ||
             flunk(
               "a destroyed nest let #{count(zone, @nest_slank)} Nest Slanks out, not #{per_nest}"
             )

    # They came out of the nest: placed where it stood.
    released = creatures_of(zone, @nest_slank, home, 100_000.0)

    for slank <- released do
      assert dist(slank.spawn_position, home) < 1.0,
             "a Nest Slank came out #{dist(slank.spawn_position, home)} m from its nest"
    end

    # They run out: a moment later they are away from the nest.
    assert eventually(
             fn ->
               zone
               |> positions(@nest_slank)
               |> Map.values()
               |> Enum.all?(&(dist(&1, home) > 3.0))
             end,
             10_000
           ) || flunk("the Nest Slanks did not run out of their nest")

    # The same nest pressed again lets nobody else out: it is gone.
    Instance.activate_unit(zone, player, nest.entity.guid)
    _ = Instance.info(zone)
    assert count(zone, @nest_slank) == per_nest

    # A second nest lets out its own.
    second = zone |> nest_units() |> hd()
    press_nest(zone, player, second)

    assert eventually(fn -> count(zone, @nest_slank) == 2 * per_nest end, 5_000) ||
             flunk("two destroyed nests let #{count(zone, @nest_slank)} Nest Slanks out")

    assert on(zone, @nests) == 2

    # A Nest Slank counts for the capture step, as the Festive Slanks do.
    capture(zone, player, unit(zone, @nest_slank), @throw, @captures)
    assert on(zone, @captures) == 1
    assert script_errors(zone) == []
  end

  test "the station's end takes the Nest Slanks away and a second run has its nests again" do
    {zone, player} = at_the_ferris_wheel()
    nest = zone |> nest_units() |> hd()
    press_nest(zone, player, nest)
    assert eventually(fn -> count(zone, @nest_slank) == FerrisSlanks.per_nest() end, 5_000)

    assert eventually(fn -> length(nest_units(zone)) == 13 end, 5_000) ||
             flunk("the destroyed nest stayed in the world")

    # The capture step done: the station is over, the slanks stand and the Nest Slanks are gone.
    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @captures}])

    assert eventually(fn -> count(zone, @nest_slank) == 0 end, 5_000) ||
             flunk("#{count(zone, @nest_slank)} Nest Slanks are left when the station is over")

    stand = positions(zone, @festive)
    Process.sleep(4_000)

    assert moved(stand, positions(zone, @festive)) == 0,
           "the Festive Slanks walk on after the station"

    # The next run's gather opens: the nest that was destroyed is put back, nothing doubles.
    assert :ok =
             trigger(zone, "FerrisSlanks", :on_public_event_objective, [
               @event,
               @gather,
               :active,
               0
             ])

    assert eventually(fn -> length(nest_units(zone)) == 14 end, 5_000) ||
             flunk("the nests are #{length(nest_units(zone))} at the second run's gather, not 14")

    assert count(zone, @nest_slank) == 0
    assert count(zone, @festive) == 24

    assert :ok =
             trigger(zone, "FerrisSlanks", :on_public_event_objective, [
               @event,
               @gather,
               :active,
               0
             ])

    _ = Instance.info(zone)
    assert length(nest_units(zone)) == 14
    assert script_errors(zone) == []
  end
end
