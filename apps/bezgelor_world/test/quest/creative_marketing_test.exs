defmodule BezgelorWorld.Quest.CreativeMarketingTest do
  @moduledoc """
  "Creative Marketing" (Quest2 5835, Whitevale; GitHub #1792): "Use the Protostar B.L.I.M.P. in Prosperity
  Junction to airdrop promotional plushies" (QuestObjective 8930, 22 of them). Twelve blimps stood 1.5 m
  apart round the objective's marker, and boarding one counted 1: players clicked the stack 22 times.

  The client tables have the ride: the objective's `data` is Spell4 31757 "Q5835 - Plushie Cannon" ("Drop
  Protostar advertisement plushies on the Ascendancy": aimed at the ground up to 100 m off, a 15 m circle,
  AoE TargetGroup 2329 = the Ascendancy factions), the one button of ActionBarShortcutSet 249; and Spline2
  7341, which nothing else uses, leaves the blimp's place, tours Augment Facility X426 and comes back.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketWriter, TaxiFlight}
  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}

  @quest 5835
  @blimp 26_359
  @cannon 31_757
  @bar 249
  @tour 7_341
  # WorldLocation2 19666, the objective's marker.
  @blimp_at {3006.164, -1029.833, 712.384}
  # Faction2 819-821 and 881: TargetGroup 2329.
  @ascendancy [819, 820, 821, 881]
  # The cannon's cooldown is 2 s.
  @cooldown_ms 2_100

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(
        world_id: 51,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: [{:spell, [@cannon], BezgelorWorld.Scripts.CreativeMarketing, nil}]
      )

    {x, y, z} = @blimp_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 26],
        health: 1_000_000
      )

    collect_packets(300)
    {:ok, id: id, zone: zone, guid: guid}
  end

  test "one blimp stands at Prosperity Junction", %{zone: zone} do
    assert [_one] = blimps(zone)
  end

  test "boarding it counts nothing, flies the tour, and leaves the blimp there to board again", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    flight = board(zone, guid)
    assert %{splines: [%{spline_id: @tour}], destination: %{position: {dx, _, dz}}} = flight
    {x, _, z} = @blimp_at
    assert :math.sqrt((dx - x) ** 2 + (dz - z) ** 2) < 10.0

    state = take_off(zone, guid, flight)
    assert objectives(id) == [0]
    [blimp] = blimps(zone)
    refute blimp.entity.guid in (player_info(zone, guid)[:hidden_units] || [])

    state = fly_to_end(state)
    refute Map.has_key?(state.session_data, :taxi_flight)
    assert eventually(fn -> player_info(zone, guid).taxi == nil end, 2_000)
    assert objectives(id) == [0], "the ride itself drops nothing"
    assert %{splines: [%{spline_id: @tour}]} = board(zone, guid)
  end

  test "the rider has the Plushie Cannon's bar for as long as the ride lasts", %{
    zone: zone,
    guid: guid
  } do
    assert BezgelorData.Store.action_bar_shortcut(@bar, 0) == {6, @cannon}
    assert press(zone, guid, @blimp_at) == :none

    flight = board(zone, guid)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    assert {:server_show_action_bar, bar_payload(@bar, guid)} in collect_packets(500)

    fly_to_end(state)
    assert {:server_show_action_bar, bar_payload(0, 0)} in collect_packets(1_000)
    assert press(zone, guid, @blimp_at) == :none
  end

  test "plushies count one for each of the Ascendancy they land on", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    take_off(zone, guid, board(zone, guid))
    {at, hit} = best_drop(zone, {2186.0, -1014.0, 748.0}, MapSet.new())
    assert length(hit) >= 2
    Instance.player_moved(zone, guid, {2186.0, -1014.0, 748.0}, nil)

    assert press(zone, guid, at) == :cast
    expected = [length(hit)]

    assert eventually(fn -> objectives(id) == expected end, 5_000),
           inspect({objectives(id), expected})

    Process.sleep(500)
    assert objectives(id) == expected
  end

  test "plushies on Prosperity Junction's own people count nothing", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    take_off(zone, guid, board(zone, guid))
    # The Prime Executive, by the quest's receiver location (WorldLocation2 19549).
    Instance.player_moved(zone, guid, {3080.0, -1010.0, 760.0}, nil)
    assert press(zone, guid, {3097.86, -1031.27, 777.24}) == :cast
    Process.sleep(2_500)
    assert objectives(id) == [0]
  end

  test "the cannon counts nothing on foot", %{id: id, zone: zone, guid: guid} do
    {at, [_ | _]} = best_drop(zone, {2186.0, -1014.0, 748.0}, MapSet.new())
    Instance.player_moved(zone, guid, {2186.0, -1014.0, 748.0}, nil)

    Instance.cast_spell(zone, guid, %{
      spell4_id: @cannon,
      target_id: 0,
      client_cast_id: 9,
      ground_position: at
    })

    Process.sleep(2_500)
    assert objectives(id) == [0]
  end

  @tag timeout: 180_000
  test "one tour is enough: 22 plushies, and the quest can be handed in", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    flight = board(zone, guid)
    take_off(zone, guid, flight)
    [spline] = flight.splines

    # A drop every 2.1 s, where the blimp is on its tour then.
    Enum.reduce_while(0..trunc(spline.cycle_ms / @cooldown_ms), MapSet.new(), fn n, dropped_on ->
      at = BezgelorCore.Spline.position_at(spline, n * @cooldown_ms)
      Instance.player_moved(zone, guid, at, nil)

      case best_drop(zone, at, dropped_on) do
        {_, []} ->
          {:cont, dropped_on}

        {point, hit} ->
          press(zone, guid, point)
          Process.sleep(@cooldown_ms)

          if objectives(id) == [22],
            do: {:halt, dropped_on},
            else: {:cont, Enum.into(hit, dropped_on)}
      end
    end)

    assert objectives(id) == [22]
    assert %{state: 2} = id |> MemoryStore.dump() |> get_in([:quests, @quest])
  end

  test "using, or talking to, a blimp is not a drop" do
    {:ok, %{objectives: [objective]}} = BezgelorWorld.Quest.Info.get(@quest)
    groups = BezgelorWorld.Quest.Relations.target_groups(@blimp)

    for kind <- [:activate, :interact, :kill],
        do: refute(ObjectiveRules.matches?(objective, {kind, @blimp}, groups), "#{kind}")
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp blimps(zone), do: creatures_of(zone, @blimp, @blimp_at, 60.0)

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp board(zone, guid) do
    Instance.board_vehicle(zone, guid, hd(blimps(zone)).entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    flight
  end

  defp take_off(zone, guid, flight) do
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    collect_packets(300)
    assert player_info(zone, guid).taxi.creature_id == @blimp
    state
  end

  # The flight's legs, one after the other, to its end.
  defp fly_to_end(state) do
    Enum.reduce_while(1..10, state, fn _, state ->
      case state.session_data do
        %{taxi_flight: %{ref: ref}} ->
          {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
          {:cont, state}

        _ ->
          {:halt, state}
      end
    end)
  end

  # The vehicle bar's first button, its reticle placed at `point` (ClientGameCommand).
  defp press(zone, guid, point) do
    Instance.bar_button(zone, guid, %{
      set: 0,
      index: 0,
      target: 0,
      position: point,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The point within reach of `from` whose 15 m circle holds the most of the Ascendancy not yet
  # dropped on, on one of them: `{point, guids in the circle}`.
  defp best_drop(zone, from, dropped_on) do
    units =
      for {_, c} <- state(zone).zone_creatures.creatures,
          c.entity.faction in @ascendancy and c.ai.state != :dead,
          do:
            {c.entity.guid, c.entity.position,
             BezgelorWorld.Spell.Unit.hit_radius(c.entity.creature_id)}

    units
    |> Enum.filter(fn {_, at, _} -> distance(at, from) < 90.0 end)
    |> Enum.map(fn {_, at, _} ->
      {at, for({guid, p, r} <- units, flat_distance(p, at) <= 15.0 + r, do: guid)}
    end)
    |> Enum.max_by(
      fn {_, hit} -> {Enum.count(hit, &(&1 not in dropped_on)), length(hit)} end,
      fn -> {from, []} end
    )
  end

  defp bar_payload(set_id, unit_id) do
    {:ok, writer} =
      ServerShowActionBar.write(
        %ServerShowActionBar{shortcut_set: 0, shortcut_set_id: set_id, unit_id: unit_id},
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  defp connection_state({world_id, instance_id} = zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid,
        entity: entity
      }
    }
  end

  defp player_info(zone, guid), do: state(zone).player_info[guid]
  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp flat_distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
