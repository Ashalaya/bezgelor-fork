defmodule BezgelorWorld.LiveEvents.WinterfestFerrisWheelStationTest do
  @moduledoc """
  The Ferris Wheel station of the SuperMall in the Sky (public event 679, world 3094): the
  group gathers outside at the Ferris Wheel Heights (`4567`, "Everyone gather outside at the
  Ferris Wheel Heights"), and there the station's three objectives open — destroy the Festive
  Slank Nests (`4488`, count 14, 140 s), capture the unique Mall Slank (`4489`, count 1, 60 s)
  and capture the Festive Slanks and Nest Slanks (`4566`, count 20) — each with the Festive
  Catcher, the spell the run puts on the members' tracker.

  The run's map of the station (`public_event_definitions.json`) opens the gather step with the
  run and the three objectives with it, and names the capture abilities as the client's rows
  give them: Spell4 77191 for the slanks (its description names the station's throw) and Spell4
  83573 for the nests (the nests' own activate spell). The objectives' timers are the client's
  (`failureTimeMs` 140000 and 60000); an optional objective that runs out fails on its own and
  the run goes on.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197

  # The station: its gather step and marker, and the three objectives that open with it.
  @gather 4567
  @gather_marker 49_035
  @captures 4566
  @nests 4488
  @mall_slank 4489

  # The capture abilities the client's rows give: the slanks' throw and the nests' activation.
  @throw 77_191
  @nest_activate 83_573
  # Creature 68121 Festive Slank, 72562 Nest Slank, 68123 the unique Mall Slank, 68124 a nest.
  @slanks [68_121, 72_562]
  @mall_slank_unit 68_123
  @nest_units [68_124, 68_140, 68_141]

  defp definition_json do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/public_event_definitions.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("events")
    |> Enum.find(&(&1["id"] == @event))
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_401,
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil}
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

  defp unit(zone, creature_id) do
    [unit | _] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    unit
  end

  # A player who has gathered at the Ferris Wheel Heights: the station's three objectives are open.
  defp at_the_ferris_wheel do
    zone = zone()
    player = enter(zone, connection(), position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000)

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

  # Cast `spell4_id` as the station's ability at a unit, through the quest ability key.
  defp capture(zone, player, unit, spell4_id, cast_id) do
    Instance.cast_objective_ability(zone, player, %{
      spell4_id: spell4_id,
      target_id: unit.entity.guid,
      client_cast_id: cast_id
    })
  end

  test "the run's map opens the station and names its capture abilities" do
    json = definition_json()

    # The station's gather step is a goal beside the run's steps (bonus): it is active from the
    # run's start, and its success opens the station's three objectives (the station's script).
    assert @gather in Map.get(json, "bonus", [])

    # The station never holds up the run: its gather and capture steps are not required for it.
    for id <- [@gather, @captures], do: assert(id in Map.get(json, "not_required", []))

    abilities = Map.get(json, "abilities", %{})

    assert %{"spell4_id" => @throw, "creatures" => slanks} = abilities[to_string(@captures)]
    assert Enum.sort(slanks) == @slanks

    assert %{"spell4_id" => @throw, "creatures" => [@mall_slank_unit]} =
             abilities[to_string(@mall_slank)]

    assert %{"spell4_id" => @nest_activate, "creatures" => nests} = abilities[to_string(@nests)]
    assert Enum.sort(nests) == @nest_units

    # The spells are the client's rows, and the objectives' timers are the client's own.
    for spell <- [@throw, @nest_activate] do
      assert {:ok, _spell4} = BezgelorData.Store.get(:spells, spell)
    end

    template = Data.template(@event)

    assert %{failure_ms: 140_000, type: :activate_target_group, count: 14} =
             Enum.find(template.objectives, &(&1.id == @nests))

    assert %{failure_ms: 60_000, type: :script, count: 1} =
             Enum.find(template.objectives, &(&1.id == @mall_slank))

    assert %{failure_ms: 0, count: 20} = Enum.find(template.objectives, &(&1.id == @captures))
  end

  test "capturing the slanks and the nests credits the station's objectives" do
    {zone, player} = at_the_ferris_wheel()

    # The station's abilities reach the members: a member who joins while the objectives are open
    # finds the capture spell on the tracker, one line per objective (reason 3, a public event
    # objective).
    late =
      enter(zone, connection(), position: wl(@gather_marker), character: [level: 20, id: 7_702])

    _ = Instance.info(zone)
    Process.sleep(800)
    IO.inspect(running(zone), label: "DBG-RUN")

    packets = collect_packets(500)
    IO.inspect(Enum.map(packets, &elem(&1, 0)) -- Enum.map(packets, &elem(&1, 0)) |> Enum.uniq() |> Enum.map(fn _ -> nil end), label: "DBG")
    IO.inspect(Enum.frequencies(Enum.map(packets, &elem(&1, 0))), label: "DBG-OPS")
    shortcuts = for {:sent, :server_quest_spell_shortcut, data, _} <- packets, do: shortcut(data)
    IO.inspect(shortcuts, label: "DBG-SHORTCUTS")

    assert {@throw, 3, @captures, true} in shortcuts
    assert {@throw, 3, @mall_slank, true} in shortcuts
    assert {@nest_activate, 3, @nests, true} in shortcuts
    refute {@throw, 3, @nests, true} in shortcuts
    assert late != player

    # A Festive Slank and a Nest Slank, captured with the throw: the station's capture step, twice.
    for {creature_id, cast_id} <- Enum.with_index(@slanks, 7) do
      capture(zone, player, unit(zone, creature_id), @throw, cast_id)
    end

    assert eventually(fn -> match?(%{count: 2}, objective(zone, @captures)) end, 5_000) ||
             flunk("the capture step is #{inspect(objective(zone, @captures))}")

    # A nest, destroyed with its own activation: the nests' objective counts it.
    capture(zone, player, unit(zone, 68_124), @nest_activate, 11)

    assert eventually(fn -> match?(%{count: 1}, objective(zone, @nests)) end, 5_000) ||
             flunk("the nests' objective is #{inspect(objective(zone, @nests))}")

    # The unique Mall Slank: its own objective.
    capture(zone, player, unit(zone, @mall_slank_unit), @throw, 12)

    assert eventually(
             fn -> match?(%{status: :succeeded}, objective(zone, @mall_slank)) end,
             5_000
           ) ||
             flunk("the Mall Slank's objective is #{inspect(objective(zone, @mall_slank))}")

    # The run goes on: the capture step is still open at 2 of its 20.
    assert %{status: :active} = objective(zone, @captures)
    assert script_errors(zone) == []
  end

  # Move an open objective's clock back `by_ms`: the zone ticks the public events off the monotonic
  # clock, and this is the clock an objective was activated at.
  defp age_objectives({world_id, instance_id} = zone, ids, by_ms) do
    Instance.via_tuple(world_id, instance_id)
    |> :sys.replace_state(fn state ->
      public_events = Map.fetch!(state, :public_events)
      event = Map.fetch!(public_events.events, @event)

      objectives =
        Map.new(event.objectives, fn {id, o} ->
          if id in ids, do: {id, %{o | activated_at: o.activated_at - by_ms}}, else: {id, o}
        end)

      events = Map.put(public_events.events, @event, %{event | objectives: objectives})
      Map.put(state, :public_events, %{public_events | events: events})
    end)

    _ = Instance.info(zone)
    :ok
  end

  test "the nests' timer runs out at 140 s and the Mall Slank's at 60 s, and the run goes on" do
    {zone, _player} = at_the_ferris_wheel()
    assert %{status: :active} = objective(zone, @nests)
    assert %{status: :active} = objective(zone, @mall_slank)

    # A second short of their timers, both are still open.
    age_objectives(zone, [@nests], 139_000)

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @nests)) end, 3_000) ||
             flunk("the nests' objective closed early: #{inspect(objective(zone, @nests))}")

    age_objectives(zone, [@mall_slank], 59_000)
    assert %{status: :active} = objective(zone, @mall_slank)

    # Past them, each fails on its own, and the run is not failed with them.
    age_objectives(zone, [@nests], 2_000)

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @nests)) end, 3_000) ||
             flunk("the nests' objective did not run out: #{inspect(objective(zone, @nests))}")

    age_objectives(zone, [@mall_slank], 2_000)

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @mall_slank)) end, 3_000) ||
             flunk(
               "the Mall Slank's objective did not run out: #{inspect(objective(zone, @mall_slank))}"
             )

    assert %{status: :active} = running(zone)
    assert %{status: :active} = objective(zone, @captures)
    assert script_errors(zone) == []
  end

  # ServerQuestSpellShortcut: the Spell4 id (18 bits), the reason (3), the source (u32), the add flag.
  defp shortcut(data) do
    alias BezgelorProtocol.PacketReader
    r = PacketReader.new(data)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source_id, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    {spell4_id, reason, source_id, add == 1}
  end
end
