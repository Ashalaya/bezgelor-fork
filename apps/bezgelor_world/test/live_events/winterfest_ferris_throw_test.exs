defmodule BezgelorWorld.LiveEvents.WinterfestFerrisThrowTest.Steps do
  @moduledoc false
  # Plays the steps before the Ferris Wheel gather, as a group would: the test names a step and the
  # zone succeeds it (`{:public_event, :succeed, ...}`), so the run moves on to the station.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestFerrisThrowTest do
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
        {:spell, [77_191], BezgelorWorld.Scripts.Winterfest.FerrisNet, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestFerrisThrowTest.Steps, nil}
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

  @net 77_192

  defp aura?(zone, guid) do
    zone
    |> Instance.get_creature(guid)
    |> Map.get(:auras)
    |> Kernel.||(%{})
    |> Enum.any?(fn {_, a} -> a.spell4_id == @net end)
  end

  defp where(zone, guid) do
    [%{entity: %{position: at}}] =
      zone
      |> creatures_of(@festive, {0.0, 0.0, 0.0}, 100_000.0)
      |> Enum.filter(&(&1.entity.guid == guid))

    at
  end

  # The cast the real client sends for the catcher (a ground-targeted spell: Spell4TargetMechanics targetType 4):
  # no unit and the point of the reticle (ClientCastObjectiveAbility, `Handler.QuestHandler.CastObjectiveAbility`).
  defp client_throw(zone, player, slank, stand) do
    guid = slank.entity.guid
    {x, y, z} = where(zone, guid)
    move(zone, player, {x + stand, y, z})
    _ = Instance.info(zone)
    {x, y, z} = where(zone, guid)
    before = on(zone, @captures)

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @throw,
      target_id: 0,
      client_cast_id: 700 + System.unique_integer([:positive]),
      ground_position: {x, y, z},
      confirm_cast: true
    })

    assert eventually(fn -> on(zone, @captures) > before end, 3_000) ||
             flunk("a ground throw at a slank #{stand} m from the thrower credited nothing")

    assert eventually(fn -> aura?(zone, guid) end, 3_000) || flunk("the slank is not netted")
  end

  test "a ground-targeted throw lands on a slank 2 m from the thrower" do
    {zone, player} = at_the_ferris_wheel()
    [a | _] = creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)
    client_throw(zone, player, a, 2.0)
  end

  test "a ground-targeted throw lands on a slank 8 m from the thrower (the point it is aimed at)" do
    {zone, player} = at_the_ferris_wheel()
    [a | _] = creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)
    client_throw(zone, player, a, 8.0)
  end
end
