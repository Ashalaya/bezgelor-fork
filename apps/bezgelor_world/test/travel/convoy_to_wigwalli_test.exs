defmodule BezgelorWorld.Travel.ConvoyToWigwalliTest do
  @moduledoc """
  "Convoy to Wigwalli" (5669, Whitevale), GitHub #2290: "Ride Far-Trader Jo's kurg to Wigwalli
  Village" (QuestObjective 8437, ActivateTargetGroup 2705: the Lopp Caravans 25221 at Thermock Hold
  and 25417 at the Dominion's side). Answering yes to the kurg's prompt did nothing. The step is
  optional (flag 0x20) and the only one, so the quest is Achieved as it is taken: the report's state.

  The kurg players use is a plain unit whose activate spell (Spell4 52452, "Board Lopp Caravan - Y/N
  CSI") holds only an Activate. The vehicle the retail script seated the rider in is its twin, "Lopp
  Caravan [Exiles] Ravel Spawn" 51507 (UnitVehicle 355, one passenger seat) or "[Dominion] Ravel
  Spawn" 51506 (358), of the same name, model, display and level. Client Spline2 7009 and 7050, which
  nothing else uses, start at the two kurgs and end beside Chief Migisi, who receives the quest.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 60_000

  @quest 5669
  @jo 25_418
  @migisi 24_172

  setup do
    for {key, ms} <- [
          taxi_takeoff_ms: 100,
          vehicle_route_set_down_ms: 50,
          vehicle_route_park_ms: 100
        ] do
      Application.put_env(:bezgelor_world, key, ms)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 840_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  for {side, kurg, at, vehicle, unit_vehicle, spline} <- [
        {"Thermock Hold", 25_221, {4249.708, -941.5729, -832.2369}, 51_507, 355, 7009},
        {"the Dominion's side", 25_417, {2762.308, -946.5465, 60.56264}, 51_506, 358, 7050}
      ] do
    test "the kurg at #{side} carries its rider to Chief Migisi in Wigwalli", %{
      id: id,
      zone: zone
    } do
      at = unquote(Macro.escape(at))
      {guid, kurg} = stand_at(zone, id, unquote(kurg), at)

      answer_prompt(zone, guid, kurg, 1)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 5_000

      assert %{
               splines: [%{spline_id: unquote(spline), speed: 12.0}],
               origin: %{position: ^at},
               vehicle: %{
                 creature_id: unquote(vehicle),
                 vehicle_id: unquote(unit_vehicle),
                 kind: :quest_vehicle
               }
             } = flight

      # The ride to its end: the rider is set down beside Chief Migisi, out of the seat.
      collect_packets(200)
      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      assert :server_vehicle_passenger_add in ops(300)
      state = Enum.reduce_while(1..10, state, fn _, state -> fly_on(state) end)
      refute Map.has_key?(state.session_data, :taxi_flight)
      ops = ops(600)
      assert :server_vehicle_passenger_remove in ops
      assert :server_movement_control in ops

      {:ok, %{position: position}} = Instance.get_entity(zone, guid)
      assert position == flight.destination.position
      assert [_] = creatures_of(zone, @migisi, position, 20.0)
    end
  end

  test "answering no to the prompt gives no ride", %{id: id, zone: zone} do
    {guid, kurg} = stand_at(zone, id, 25_221, {4249.708, -941.5729, -832.2369})
    answer_prompt(zone, guid, kurg, 0)
    refute_receive {:connection_message, {:vehicle_route, _}}, 1_500
  end

  # Take the quest from the Far-Trader Jo beside the kurg, then walk up to the kurg.
  defp stand_at(zone, id, creature_id, {x, y, z} = at) do
    [jo] = creatures_of(zone, @jo, at, 15.0)
    {jx, jy, jz} = jo.entity.position
    by_jo = {jx + 1.0, jy, jz}

    guid =
      enter(zone, connection(), id: id, position: by_jo, character: [level: 27], health: 5_000)

    collect_packets(300)
    Instance.quest_accept(zone, guid, @quest)

    assert eventually(fn -> match?(%{state: 2, objectives: [1]}, quest(id)) end, 2_000),
           inspect(quest(id))

    near = {x + 1.5, y, z}
    [%{entity: %{guid: kurg}}] = creatures_of(zone, creature_id, at, 1.0)
    yaw = BezgelorCore.Telegraph.angle_to(near, at)
    Instance.player_moved(zone, guid, near, {yaw, 0.0, 0.0})
    collect_packets(300)
    {guid, kurg}
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  # Using the kurg opens the client's yes/no window; `response` is its answer.
  defp answer_prompt(zone, guid, kurg, response) do
    Instance.activate_unit(zone, guid, kurg, :cast, 7)
    <<cast_id::little-32, _::binary>> = await_spell_start(52_452)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, response)
  end

  defp ops(ms), do: ms |> collect_packets() |> Enum.map(&elem(&1, 0))

  # The rider's connection, as BezgelorProtocol.TaxiFlight sees it (the test process runs it).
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

  # The flight's legs, one after the other, to its end.
  defp fly_on(%{session_data: %{taxi_flight: %{ref: ref}}} = state) do
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    {:cont, state}
  end

  defp fly_on(state), do: {:halt, state}
end
