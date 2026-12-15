defmodule BezgelorWorld.Handler.ToggleWeaponsHandlerTest do
  @moduledoc """
  Drawing and sheathing weapons (ClientToggleWeapons 0x0177, one bit, true = sheathed): the message
  had no handler, so other players never saw the weapons come out or go away. NexusForever sets the
  player's Stat Sheathed (15) from the bit (`ClientToggleWeaponsHandler`); the zone tells the other
  players in it with ServerEntityStatUpdateInteger.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{PacketReader, PacketRegistry, PacketWriter}
  alias BezgelorWorld.Handler.ToggleWeaponsHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @position {100.0, 0.0, 100.0}
  @stat_sheathed 15

  setup do
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter({world_id, instance_id} = zone, id) do
    entity = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "P#{id}",
      level: 3,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{id: id, name: "P#{id}", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}
    :ok = Instance.enter(zone, entity, character, connection(id))

    %{
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: EntityId.player(id)
      }
    }
  end

  defp payload(sheathed) do
    PacketWriter.new() |> PacketWriter.write_bits(sheathed, 1) |> PacketWriter.to_binary()
  end

  # The Stat Sheathed updates a connection got: [{unit, value}].
  defp sheathed_updates(tag) do
    receive do
      {^tag, :server_entity_stat_update_integer, data} ->
        r = PacketReader.new(data)
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, stat, r} = PacketReader.read_bits(r, 5)
        {:ok, value, _} = PacketReader.read_bits(r, 32)
        rest = sheathed_updates(tag)
        if stat == @stat_sheathed, do: [{unit, value} | rest], else: rest

      {^tag, _other, _data} ->
        sheathed_updates(tag)
    after
      300 -> []
    end
  end

  test "ClientToggleWeapons has a handler" do
    assert PacketRegistry.lookup(:client_toggle_weapons) == ToggleWeaponsHandler
  end

  test "the bit is read: true is sheathed" do
    assert ToggleWeaponsHandler.read(payload(1)) == {:ok, true}
    assert ToggleWeaponsHandler.read(payload(0)) == {:ok, false}
    assert {:error, _} = ToggleWeaponsHandler.read(<<>>)
  end

  test "other players are told the weapons are out, then away", %{zone: zone} do
    mine = enter(zone, 801)
    _other = enter(zone, 802)
    # Entering sends packets of its own; let them arrive and drop them.
    sheathed_updates(802)

    {:ok, _} = ToggleWeaponsHandler.handle(payload(0), mine)
    assert sheathed_updates(802) == [{EntityId.player(801), 0}]

    {:ok, _} = ToggleWeaponsHandler.handle(payload(1), mine)
    assert sheathed_updates(802) == [{EntityId.player(801), 1}]
  end

  test "the player who toggled is not sent its own change", %{zone: zone} do
    mine = enter(zone, 803)
    sheathed_updates(803)

    {:ok, _} = ToggleWeaponsHandler.handle(payload(0), mine)
    assert sheathed_updates(803) == []
  end

  test "a message outside the world changes nothing" do
    state = %{session_data: %{}}
    assert ToggleWeaponsHandler.handle(payload(0), state) == {:ok, state}
  end
end
