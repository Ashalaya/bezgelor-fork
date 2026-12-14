defmodule BezgelorWorld.Travel.RoadKillExileBoardTest do
  @moduledoc """
  Tester report on "Road Kill" (5535, Exile): "Cannot board but right click give quest credit." The Corpse
  Rider hoverbike 24340 stands 2 m off the player; the right click (ClientActivateUnit) and F
  (ClientVehicleBoard) must both seat him, and one flow must board and count the objective.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.VehicleSeats

  @quest 5535
  @bike 24_340
  @spot {4229.262, -943.115, 330.166}

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, %{objectives: objectives}} = BezgelorWorld.Quest.Info.get(@quest)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: Enum.map(objectives, fn _ -> 0 end),
      reset: nil
    })

    zone = start_zone(world_id: 51, instance_id: 850_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp player(zone, id, bike) do
    {x, y, z} = bike.entity.position

    guid =
      enter(zone, connection(), id: id, position: {x + 2.0, y, z}, character: [level: 34], health: 1_000)

    collect_packets(300)
    guid
  end

  defp bike(zone) do
    creatures_of(zone, @bike, @spot, 10.0) |> List.first() || flunk("no bike")
  end

  # The seat packet the board sends (the rider sits), among what the connection received.
  defp seated?(_zone, _guid),
    do: :server_vehicle_passenger_add in Enum.map(collect_packets(300), &elem(&1, 0))

  test "F: ClientVehicleBoard seats the player and counts the objective", %{id: id, zone: zone} do
    bike = bike(zone)
    guid = player(zone, id, bike)
    Instance.board_vehicle(zone, guid, bike.entity.guid, 3, 0)
    _ = Instance.info(zone)
    assert seated?(zone, guid)
    assert Enum.sum(objectives(id)) >= 1
  end

  test "right click then F: the activation does not spend the bike before the board", %{id: id, zone: zone} do
    assert %{seats: %{0 => 1}} = VehicleSeats.vehicle(@bike)
    bike = bike(zone)
    guid = player(zone, id, bike)
    Instance.activate_unit(zone, guid, bike.entity.guid, :plain)
    Instance.activate_unit(zone, guid, bike.entity.guid, :cast, 7)
    _ = Instance.info(zone)
    Instance.board_vehicle(zone, guid, bike.entity.guid, 3, 0)
    _ = Instance.info(zone)
    assert seated?(zone, guid)
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
