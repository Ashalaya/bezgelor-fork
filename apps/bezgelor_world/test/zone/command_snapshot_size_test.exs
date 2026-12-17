defmodule BezgelorWorld.Zone.CommandSnapshotSizeTest do
  @moduledoc """
  A command snapshot (`Instance.command_snapshot/4`) is copied into the connection process that asks
  for it (`/c why`, `/c guess`, a Field Kit report's "why" lines). It must stay small whatever the
  zone holds: in production a snapshot from Southern Wilderrun (world 22) carried a closure over the
  zone's whole creature table, and copying it took the connection past its heap limit, which killed
  it and dropped the player (#2489).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 300_000

  @world 22
  # Southern Wilderrun, among its creatures.
  @here {1965.74707, -779.844177, -2344.674316}
  # Words a snapshot may take when copied (2 MB on a 64-bit node): its own fields, not the zone's.
  @max_words 262_144

  setup do
    started =
      if is_nil(GenServer.whereis(Instance.via_tuple(@world, 1))) do
        {:ok, zone} = InstanceSupervisor.start_instance(@world, 1)
        :sys.get_state(zone, 120_000)
        true
      end

    on_exit(fn -> if started, do: InstanceSupervisor.stop_instance(@world, 1) end)

    character_id = 710_000 + System.unique_integer([:positive])
    guid = EntityId.player(character_id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Size",
      level: 35,
      position: @here,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: character_id,
      name: "Size",
      class: 1,
      race: 1,
      level: 35,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: @world,
      world_zone_id: 1492,
      title: 0
    }

    :ok = Instance.enter({@world, 1}, player, character, self())
    {:ok, guid: guid}
  end

  test "a snapshot from a populated Southern Wilderrun copies its own fields, not the zone",
       ctx do
    creatures = length(Instance.creatures_in_range({@world, 1}, @here, 100_000.0))
    assert creatures > 1_000, "world 22 should be populated: #{creatures} creatures"

    assert {:ok, snap} = Instance.command_snapshot({@world, 1}, ctx.guid, nil)
    words = :erts_debug.flat_size(snap)

    assert words < @max_words,
           "snapshot is #{words} words (#{creatures} creatures in the zone); by field: " <>
             inspect(sizes(snap)) <> "; unit: " <> inspect(sizes(snap.unit))
  end

  test "the snapshot's unit still answers prerequisite 31 (a creature within range) as the zone does",
       ctx do
    assert {:ok, %{unit: %{creature_near?: near?}}} =
             Instance.command_snapshot({@world, 1}, ctx.guid, nil)

    %{entity: %{creature_id: id, position: {x, y, z}}} =
      {@world, 1}
      |> Instance.creatures_in_range(@here, 60.0)
      |> Enum.find(&(is_integer(&1.entity.creature_id) and &1.entity.creature_id > 0))

    assert near?.(id, {x + 3.0, y, z}, 5.0)
    refute near?.(id, {x + 10_000.0, y, z}, 5.0)
    refute near?.(999_999_999, @here, 500.0)
  end

  defp sizes(map) do
    map
    |> Enum.map(fn {k, v} -> {k, :erts_debug.flat_size(v)} end)
    |> Enum.sort_by(&(-elem(&1, 1)))
    |> Enum.take(6)
  end
end
