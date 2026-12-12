defmodule BezgelorWorld.Zone.WornCacheLeaveTest do
  @moduledoc """
  A zone drops what it holds of a player's equipment when it leaves, and reads it again when it
  enters: with a loaded character record, as the game enters one.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  setup do
    world_id = 980_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, zone_pid: pid}
  end

  test "a loaded character enters, leaves, enters again and is transferred out", %{zone: zone, zone_pid: pid} do
    {_account, character} = account_with_character()
    character = BezgelorDb.Characters.get_character(character.id)
    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    connection = spawn_link(fn -> Process.sleep(:infinity) end)

    :ok = Instance.enter(zone, entity, character, connection)
    :ok = Instance.enter(zone, entity, character, connection)
    assert {:ok, _} = Instance.leave(zone, guid)
    :ok = Instance.enter(zone, entity, character, connection)
    assert {:ok, _, _} = Instance.transfer_out(zone, guid)
    assert Process.alive?(pid)
  end
end
