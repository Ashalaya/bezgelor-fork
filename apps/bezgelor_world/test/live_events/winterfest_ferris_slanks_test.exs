defmodule BezgelorWorld.LiveEvents.WinterfestFerrisSlanksTest.Steps do
  @moduledoc false
  # Plays the steps before the Ferris Wheel gather, as a group would: the test names a step and the
  # zone succeeds it (`{:public_event, :succeed, ...}`), so the run moves on to the station.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  # The run is over (a result) or a step fails, as the zone does when a group wins, loses or a game master ends it.
  def on_signal(:complete, {event, result}, _ctx), do: [{:public_event, :complete, event, result}]

  def on_signal(:fail, {event, objective}, _ctx),
    do: [{:public_event, :fail, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestFerrisSlanksTest do
  @moduledoc """
  The slanks of the Ferris Wheel Heights (SuperMall in the Sky, public event 679, world 3094), as retail
  played them (`winterfest-stations-recordings.md`, Ferris Wheel Heights): the Festive Slanks wander about
  the streets, and a destroyed nest lets its Nest Slanks run out. Before a nest is destroyed no Nest Slank
  stands in the world (`BezgelorWorld.Scripts.Winterfest.FerrisSlanks`).

  The nest's slank count is the script's own choice (the client's rows give none), so the tests read it from
  the script. A caught slank lies in the client's net (Spell4 77192, a Disable) and counts once
  (`BezgelorWorld.Scripts.Winterfest.FerrisNet`); the circuits walk on the terrain (a written heightmap of
  the map "ProtostarWinterfest").
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.Faction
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
    run = BezgelorWorld.MallRunStations.with_finished(real, [@gather | others])
    # (a test that wants an empty run reset in seconds, not in the 3 minutes it waits)
    case Process.get(:idle_reset_ms) do
      nil -> run
      ms -> Map.put(run, :idle_reset_ms, ms)
    end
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
        {:spell, [77_191], BezgelorWorld.Scripts.Winterfest.FerrisNet, nil},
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
    {zone, player, nil} = at_the_ferris_wheel(false)
    {zone, player}
  end

  # With `two?`, a second player (character 7702) is in the zone from the start and walks to the same markers.
  defp at_the_ferris_wheel(two?) do
    zone = zone()
    player = enter(zone, connection(), position: wl(47_085), character: [level: 20])

    second =
      if two?,
        do: enter(zone, connection(), id: 7_702, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    if second, do: move(zone, second, wl(@greeter_marker))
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
    if second, do: move(zone, second, wl(@gather_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    for id <- [@captures, @nests, @mall_slank] do
      assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 5_000) ||
               flunk("objective #{id} is #{inspect(objective(zone, id))}, not active")
    end

    {zone, player, second}
  end

  # Use the station's ability on `unit` until objective `id` counts one more. The throw carries a
  # 4 s cooldown of its own and every press waits on the global cooldown, so a capture that
  # follows another is pressed again, as a player waits the cooldowns out.
  defp capture(zone, player, unit, spell4_id, id, tries \\ 20) do
    unit = current(zone, unit)
    lone(zone, unit)
    move(zone, player, unit.entity.position)
    _ = Instance.info(zone)
    press(zone, player, unit, spell4_id, id, on(zone, id), tries)
  end

  # The unit as it stands now (a slank walks on after the test took its snapshot).
  defp current(zone, unit) do
    zone
    |> Instance.creatures_in_range(unit.entity.position, 80.0, true)
    |> Enum.find(unit, &(&1.entity.guid == unit.entity.guid))
  end

  # The catcher takes the 3 nearest slanks within 5 m of its point (constraints 277), and a client's throw at a
  # slank lands on every one beside it. A test of one catch stands the others away from the one it throws at
  # (the throw tests place them as they want).
  defp lone(zone, unit) do
    {x, y, z} = here = unit.entity.position

    others =
      for id <- [@festive, 68_123, @nest_slank],
          c <- creatures_of(zone, id, here, 7.0),
          c.entity.guid != unit.entity.guid,
          do: c.entity.guid

    for {guid, i} <- Enum.with_index(others) do
      at = {x + 40.0 + i * 3.0, y, z}

      Instance.update_creature(zone, guid, fn creature ->
        ai = %{
          creature.ai
          | state: :idle,
            wander_enabled: false,
            patrol_enabled: false,
            patrol_waypoints: [],
            movement_path: [],
            movement_start_time: nil,
            patrol_pause_until: nil
        }

        %{creature | ai: ai, entity: %{creature.entity | position: at}}
      end)
    end

    _ = Instance.info(zone)
    :ok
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

  # -- the net: a caught slank lies still, and counts once -------------------------------

  @net 77_192

  defp aura?(zone, guid) do
    case Instance.get_creature(zone, guid) do
      nil ->
        false

      creature ->
        Enum.any?(Map.get(creature, :auras) || %{}, fn {_, a} -> a.spell4_id == @net end)
    end
  end

  defp position_of(zone, guid) do
    [%{entity: %{position: at}}] =
      zone
      |> creatures_of(@festive, {0.0, 0.0, 0.0}, 100_000.0)
      |> Enum.filter(&(&1.entity.guid == guid))

    at
  end

  test "a caught slank lies in the client's net where it was caught, and counts" do
    {zone, player} = at_the_ferris_wheel()
    [a, b | _] = creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)

    capture(zone, player, a, @throw, @captures)
    assert on(zone, @captures) == 1

    # The net is on it (Disable, until removed), and it does not walk on: a second later it is where it was.
    assert eventually(fn -> aura?(zone, a.entity.guid) end, 3_000) ||
             flunk("the caught slank is not in a net (Spell4 #{@net})")

    caught_at = position_of(zone, a.entity.guid)
    Process.sleep(1_500)
    assert position_of(zone, a.entity.guid) == caught_at, "the netted slank walked on"

    # A second slank counts as the second.
    capture(zone, player, b, @throw, @captures)
    assert on(zone, @captures) == 2
    assert script_errors(zone) == []
  end

  test "the nets come off when the station is over" do
    {zone, player} = at_the_ferris_wheel()
    a = unit(zone, @festive)
    capture(zone, player, a, @throw, @captures)
    assert eventually(fn -> aura?(zone, a.entity.guid) end, 3_000)

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @captures}])

    # (the slank is still in the world, 5.5 s not being over: it is the net that is off)
    assert eventually(
             fn ->
               Instance.get_creature(zone, a.entity.guid) != nil and
                 not aura?(zone, a.entity.guid)
             end,
             3_000
           ) || flunk("the slank is still in its net after the station")
  end

  # -- the ground ------------------------------------------------------------------------

  @tmp Path.join(
         System.tmp_dir!(),
         "bezgelor_ferris_ground_#{System.unique_integer([:positive])}"
       )

  # A slope the circuits climb: the ground rises 5 cm for each metre of x (the instance document puts every slank
  # at y = -863.589, which is no ground there but at x = 100).
  defp slope(x), do: -863.62 + 0.05 * (x - 100)

  defp write_slope do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 578::little-32>>

    cells =
      for _cz <- 0..15, cx <- 0..15, into: <<>> do
        for _vz <- 0..16,
            vx <- 0..16,
            into: <<>>,
            do: <<round((slope(cx * 32 + vx * 2) + 2048) * 8)::little-16>>
      end

    File.write!(Path.join(@tmp, "ProtostarWinterfest.bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])

    dir = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      if dir,
        do: Application.put_env(:bezgelor_data, :terrain_dir, dir),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)
  end

  defp off_ground(zone, creature_id) do
    for c <- creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0),
        c.ai.state == :patrol,
        {x, y, _z} <- c.ai.movement_path,
        abs(y - slope(x)) > 0.3,
        do: {c.entity.guid, x, y, slope(x)}
  end

  test "the slanks' circuits follow the ground: every point of a leg is on the terrain under it" do
    write_slope()
    {zone, player} = at_the_ferris_wheel()

    assert eventually(
             fn ->
               zone
               |> creatures_of(@festive, {0.0, 0.0, 0.0}, 100_000.0)
               |> Enum.count(&(&1.ai.state == :patrol)) >= 12
             end,
             15_000
           ) || flunk("the Festive Slanks do not patrol")

    assert off_ground(zone, @festive) == []

    # The Nest Slanks that run out of a nest walk on it too.
    nest = zone |> nest_units() |> hd()
    press_nest(zone, player, nest)
    assert eventually(fn -> count(zone, @nest_slank) == FerrisSlanks.per_nest() end, 5_000)

    assert eventually(
             fn ->
               zone
               |> creatures_of(@nest_slank, {0.0, 0.0, 0.0}, 100_000.0)
               |> Enum.all?(&(&1.ai.state == :patrol))
             end,
             10_000
           )

    assert off_ground(zone, @nest_slank) == []
  end

  test "the circuits keep clear of the units the instance places (where a clear one exists)" do
    {zone, _player} = at_the_ferris_wheel()

    assert eventually(
             fn ->
               zone
               |> creatures_of(@festive, {0.0, 0.0, 0.0}, 100_000.0)
               |> Enum.count(&(&1.ai.state == :patrol)) >= 12
             end,
             15_000
           )

    props =
      for spawn <- BezgelorData.Instances.spawns(BezgelorData.Instances.for_world(@mall), :normal),
          spawn.creature_id not in [@festive, 68_123, @nest_slank],
          {x, _y, z} = spawn.position,
          do: {x, z}

    slanks = creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)

    # A leg of a circuit (the ring of its points) that runs within 2 m of a placed unit, the unit beside the
    # slank's own home aside. A few homes stand among placed units, where no circuit is clear (the script keeps
    # the first it drew there); the others must be.
    blocked =
      for c <- slanks,
          {hx, _, hz} = c.spawn_position,
          points = for(%{position: {x, _, z}} <- c.ai.patrol_waypoints, do: {x, z}),
          legs = Enum.zip(points, tl(points) ++ [hd(points)]),
          Enum.any?(props, fn {px, pz} = prop ->
            :math.sqrt(:math.pow(px - hx, 2) + :math.pow(pz - hz, 2)) > 2.0 and
              Enum.any?(legs, fn {a, b} -> distance_to_leg(prop, a, b) <= 2.0 end)
          end),
          do: c.entity.guid

    assert length(slanks) == 24

    assert length(blocked) <= 5,
           "#{length(blocked)} of 24 circuits run through a placed unit (a few homes stand among them)"
  end

  test "every Nest Slank's circuit keeps 4 m from its nest and its legs clear of placed units, at all 14 nests" do
    {zone, player} = at_the_ferris_wheel()

    # (one nest at a time: the next is pressed when the slanks of the last are out)
    for k <- 1..14 do
      zone |> nest_units() |> hd() |> then(&press_nest(zone, player, &1))

      assert eventually(fn -> count(zone, @nest_slank) == k * FerrisSlanks.per_nest() end, 8_000) ||
               flunk("#{count(zone, @nest_slank)} Nest Slanks after #{k} nests were pressed")

      # (and the pressed nest has left the world, so the next press is another nest)
      assert eventually(fn -> length(nest_units(zone)) == 14 - k end, 8_000) ||
               flunk("#{length(nest_units(zone))} nests stand after #{k} were pressed")
    end

    assert eventually(
             fn ->
               zone
               |> creatures_of(@nest_slank, {0.0, 0.0, 0.0}, 100_000.0)
               |> Enum.all?(&(length(&1.ai.patrol_waypoints) == 4))
             end,
             5_000
           )

    props =
      for spawn <- BezgelorData.Instances.spawns(BezgelorData.Instances.for_world(@mall), :normal),
          spawn.creature_id not in [@festive, 68_123, @nest_slank],
          {x, _y, z} = spawn.position,
          do: {x, z}

    for c <- creatures_of(zone, @nest_slank, {0.0, 0.0, 0.0}, 100_000.0) do
      {nx, _, nz} = nest = c.spawn_position
      points = for %{position: {x, _, z}} <- c.ai.patrol_waypoints, do: {x, z}

      for {x, z} <- points do
        assert :math.sqrt(:math.pow(x - nx, 2) + :math.pow(z - nz, 2)) >= 3.99,
               "a Nest Slank's circuit has a point #{inspect({x, z})} nearer than 4 m to its nest #{inspect(nest)}"
      end

      for {a, b} <- Enum.zip(points, tl(points) ++ [hd(points)]),
          {px, pz} = prop <- props,
          :math.sqrt(:math.pow(px - nx, 2) + :math.pow(pz - nz, 2)) > 2.0 do
        assert distance_to_leg(prop, a, b) > 2.0,
               "a leg of a Nest Slank from #{inspect(nest)} runs within 2 m of the placed unit at #{inspect(prop)}"
      end
    end
  end

  defp distance_to_leg({px, pz}, {ax, az}, {bx, bz}) do
    dx = bx - ax
    dz = bz - az
    len2 = dx * dx + dz * dz
    t = if len2 == 0, do: 0.0, else: max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / len2))
    :math.sqrt(:math.pow(px - (ax + t * dx), 2) + :math.pow(pz - (az + t * dz), 2))
  end

  # -- never attack ----------------------------------------------------------------------

  test "the slanks never attack: neutral to both player factions, with no hostile standing" do
    for creature_id <- [@festive, 68_123, @nest_slank] do
      assert {:ok, %{factionId: faction}} = BezgelorData.Store.get_creature_full(creature_id)
      assert faction == 988, "creature #{creature_id} is of faction #{faction}, not 988"

      for player_faction <- [166, 167] do
        assert Faction.disposition(faction, player_faction) != :hostile,
               "slank #{creature_id} is hostile to faction #{player_faction}"
      end
    end
  end

  # -- the nest's guard, a member who leaves, a member who dies ----------------------------

  test "a nest pressed twice in a row, by two players, lets its slanks out once" do
    {zone, a, b} = at_the_ferris_wheel(true)
    nest = zone |> nest_units() |> hd()
    move(zone, a, nest.entity.position)
    move(zone, b, nest.entity.position)
    _ = Instance.info(zone)

    Instance.activate_unit(zone, a, nest.entity.guid)
    Instance.activate_unit(zone, b, nest.entity.guid)
    Instance.activate_unit(zone, a, nest.entity.guid)

    assert eventually(fn -> count(zone, @nest_slank) >= FerrisSlanks.per_nest() end, 5_000)
    Process.sleep(2_000)

    assert count(zone, @nest_slank) == FerrisSlanks.per_nest(),
           "#{count(zone, @nest_slank)} Nest Slanks came out of one nest"

    assert script_errors(zone) == []
  end

  test "a member who leaves does not stop the station for the one who stays" do
    {zone, a, b} = at_the_ferris_wheel(true)
    [one, two, three | _] = creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)

    capture(zone, a, one, @throw, @captures)
    assert on(zone, @captures) == 1

    # (it leaves from beside the third slank, in reach of it)
    move(zone, a, three.entity.position)
    _ = Instance.info(zone)
    Instance.leave(zone, a)
    _ = Instance.info(zone)

    # What the one who left caught stays counted; the one who stays goes on.
    assert on(zone, @captures) == 1
    capture(zone, b, two, @throw, @captures)
    assert on(zone, @captures) == 2

    # The one who left can no longer count anything.
    Process.sleep(4_200)

    Instance.cast_objective_ability(zone, a, %{
      spell4_id: @throw,
      target_id: three.entity.guid,
      client_cast_id: 901
    })

    Process.sleep(1_500)
    assert on(zone, @captures) == 2, "a player who left caught a slank"
    assert %{status: :active} = objective(zone, @captures)
    assert script_errors(zone) == []
  end

  test "a member who dies does not stop the station for the one who lives, and a dead one catches nothing" do
    {zone, a, b} = at_the_ferris_wheel(true)
    [one, two | _] = creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)

    # (it dies beside the second slank, in reach of it)
    move(zone, a, two.entity.position)
    _ = Instance.info(zone)
    Instance.death_admin(zone, a, :kill)
    _ = Instance.info(zone)

    capture(zone, b, one, @throw, @captures)
    assert on(zone, @captures) == 1

    Instance.cast_objective_ability(zone, a, %{
      spell4_id: @throw,
      target_id: two.entity.guid,
      client_cast_id: 902
    })

    Process.sleep(2_000)
    assert on(zone, @captures) == 1, "a dead player caught a slank"
    assert %{status: :active} = objective(zone, @captures)
    assert script_errors(zone) == []
  end

  # -- the station's end, however it comes -------------------------------------------------

  # The station is running: a nest is destroyed (its Nest Slanks are out), a Festive Slank is caught (it lies in
  # its net) and the others walk. Returns the netted slank and the Festive Slanks' positions as they walk.
  defp running_station(zone, player) do
    nest = zone |> nest_units() |> hd()
    press_nest(zone, player, nest)

    assert eventually(fn -> count(zone, @nest_slank) == FerrisSlanks.per_nest() end, 5_000) ||
             flunk("the nest let no Nest Slanks out")

    before = positions(zone, @festive)
    Process.sleep(3_000)

    assert moved(before, positions(zone, @festive)) > 0,
           "the Festive Slanks do not walk while the station runs"

    a = unit(zone, @festive)
    capture(zone, player, a, @throw, @captures)

    assert eventually(fn -> aura?(zone, a.entity.guid) end, 3_000) ||
             flunk("the slank is not netted")

    a
  end

  # What the end of the station does, whatever ended it: no Nest Slank is left, the net is off the slank that was
  # caught (the slank itself is still there: its 5.5 s are not over), and the others stand where they are.
  defp assert_station_over(zone, a) do
    assert eventually(fn -> count(zone, @nest_slank) == 0 end, 5_000) ||
             flunk("#{count(zone, @nest_slank)} Nest Slanks are left when the station is over")

    assert eventually(
             fn ->
               Instance.get_creature(zone, a.entity.guid) != nil and
                 not aura?(zone, a.entity.guid)
             end,
             3_000
           ) || flunk("the slank is still in its net after the station")

    stand = positions(zone, @festive)
    Process.sleep(3_000)

    assert moved(stand, positions(zone, @festive)) == 0,
           "the Festive Slanks walk on after the station"

    assert script_errors(zone) == []
  end

  test "the run finishing ends the station: the Nest Slanks go, the nets come off, the slanks stand" do
    {zone, player} = at_the_ferris_wheel()
    a = running_station(zone, player)

    assert :ok = trigger(zone, "Steps", :on_signal, [:complete, {@event, :success}])
    assert_station_over(zone, a)
  end

  test "the run failing ends the station the same way" do
    {zone, player} = at_the_ferris_wheel()
    a = running_station(zone, player)

    assert :ok = trigger(zone, "Steps", :on_signal, [:complete, {@event, :failure}])
    assert_station_over(zone, a)
  end

  test "the capture step failing ends the station the same way" do
    {zone, player} = at_the_ferris_wheel()
    a = running_station(zone, player)

    assert :ok = trigger(zone, "Steps", :on_signal, [:fail, {@event, @captures}])
    assert_station_over(zone, a)
  end

  test "everybody leaving ends the station when the empty run is reset" do
    Process.put(:idle_reset_ms, 2_000)
    {zone, player} = at_the_ferris_wheel()
    a = running_station(zone, player)

    Instance.leave(zone, player)
    _ = Instance.info(zone)

    assert_station_over(zone, a)
  end
end
