defmodule BezgelorWorld.Zone.FirestormTankDeathTest do
  @moduledoc """
  The Firestorm Tank of Fort Firestorm (Everstar Grove, Creature2 27575, the unit of public event 252
  "Firestorm's Fury") dies at zero health for those who watch it: the killing blow sends its health as 0
  and its death state, and nothing after it brings the unit back (a later health above 0, a death state
  alive, a new create showing it alive) before its corpse goes. Players reported it staying up at 1 health
  with no death, after the kill had been credited.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers

  @tank 27_575
  @fury 252
  @spawn {620.2628, -948.4663, -3428.38}
  # Where the first report was filed (Everstar Grove, Fort Firestorm).
  @reporter {642.5, -948.4, -3402.8}

  setup do
    zone = start_zone(world_id: 990, instance_id: 913_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  test "the killing blow leaves the tank dead on the client, and nothing revives it", %{
    zone: zone
  } do
    assert [%{entity: %{guid: tank, health: health}}] = creatures_of(zone, @tank, @spawn, 30.0)
    assert health > 1

    conn = connection()
    CreatureViewers.add(tank, conn)
    on_exit(fn -> CreatureViewers.remove(tank, conn) end)

    player =
      enter(zone, conn,
        position: {900.0, -948.4, -3402.8},
        health: 100_000,
        character: [level: 6]
      )

    _ = collect_packets(500)

    # The player walks up to Fort Firestorm: Firestorm's Fury starts, with the tank as its unit.
    Instance.player_moved(zone, player, @reporter, {0.0, 0.0, 0.0})
    await_packet(:server_public_event_start, 3_000)
    assert %{@fury => %{status: :active, units: 1}} = public_events(zone)

    # It is created as a NonPlayer (entity type 0), a type the client puts in its dead state. The client's
    # death (WildStar64.exe 0x14045ec90) leaves units of types 1, 4, 8, 10, 11, 12, 14, 17, 18, 19, 22, 23,
    # 25, 30 and 36 standing.
    [create | _] =
      BezgelorProtocol.CreatureView.packets_for(hd(creatures_of(zone, @tank, @spawn, 30.0)))

    assert entity_type(create) == 0

    # Worn down, then the killing blow.
    assert {:ok, :damaged, _} = damage(zone, tank, player, health - 1)
    assert {:ok, :killed, _} = damage(zone, tank, player, 1)

    packets = collect_packets(3_000) |> Enum.filter(&about?(&1, tank))

    assert {:server_entity_health_update, 0} in Enum.map(packets, &decode/1)
    assert death = Enum.find_index(packets, &(decode(&1) == {:server_entity_death_state, :dead}))

    after_death = packets |> Enum.drop(death + 1) |> Enum.map(&decode/1)
    refute {:server_entity_death_state, :alive} in after_death
    refute Enum.any?(after_death, &match?({:server_entity_health_update, h} when h > 0, &1))
    refute Enum.any?(after_death, &match?({:server_entity_create, _}, &1))

    # The kill is credited: the event's objective is done.
    assert %{@fury => %{status: :success}} = public_events(zone)

    # Dead on the server too: no more damage lands.
    assert {:error, :creature_dead} = damage(zone, tank, player, 1)
  end

  defp about?({_op, data}, guid) do
    match?({:ok, ^guid, _}, PacketReader.read_uint32(PacketReader.new(data)))
  end

  defp entity_type({:server_entity_create, data}) do
    {:ok, _guid, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, type, _} = PacketReader.read_bits(r, 6)
    type
  end

  defp decode({:server_entity_health_update = op, data}) do
    {:ok, _unit, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, health, _} = PacketReader.read_uint32(r)
    {op, health}
  end

  defp decode({:server_entity_death_state = op, data}) do
    {:ok, _unit, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, dead, _} = PacketReader.read_bits(r, 1)
    {op, if(dead == 1, do: :dead, else: :alive)}
  end

  defp decode({op, _data}), do: {op, nil}
end
