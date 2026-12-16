defmodule BezgelorWorld.Zone.SettlerResourceNodeTypeTest do
  @moduledoc """
  Settler resources could not be picked up: the player walked to the node and stopped (production
  reports, Salvaged Machine Parts 25492, Pulsating Power Crystal 25493, Structural Carbon Rod 25495).

  Every "Common Settler Resource" creature is a CollectableUnit (Creature2 CreationTypeEnum 8), and
  the client gives such a unit its Collect activation (WildStar64.exe 0x140479560: CreationTypeEnum 8,
  and for a Settler activationFlags 0x40). That activation's handler (0x14039d640 -> 0x14039d0f0)
  goes on only when the unit is a Chest or a CollectableUnit (0x1403a6440, the unit's EntityType 1
  or 8) or has loot; it then casts the unit's activate spell (ClientActivateUnitCast). The zone
  spawned the nodes as NonPlayer units (EntityType 0), so the client walked into range and sent
  nothing. A dynamically spawned unit whose Creature2 is a CollectableUnit is now created as one,
  as the captured CollectableUnits (the Exile Supply Crates 12919, the same activate spell 1817)
  are.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  # Settler's Reach hub, Northern Wilds (world 426): a settler resource place (17542).
  @resource_place {4041.0, -728.0, -5424.0}
  @node_creature 25_492
  @collectable_unit 8

  @tag skip: @needs_client_data
  test "a Settler resource node is created on the client as a CollectableUnit" do
    zone = start_zone(world_id: 426, instance_id: 850_000 + System.unique_integer([:positive]))
    guid = enter(zone, connection(), id: 91_002, position: @resource_place, character: [level: 5])

    Instance.path(zone, guid, {:zone, 595})
    Instance.path(zone, guid, {:force_change, 1})

    node =
      eventually(
        fn -> List.first(creatures_of(zone, @node_creature, @resource_place, 40.0)) end,
        3_000
      )

    assert node, "no Settler resource node after the path was taken up"
    assert node.spawn_def.entity_type == @collectable_unit

    assert entity_type_sent(node.entity.guid, 5_000) == @collectable_unit,
           "the client was not told the node is a CollectableUnit"
  end

  # The EntityType of the ServerEntityCreate the player got for `unit`: Guid (32), EntityType (6).
  defp entity_type_sent(unit, timeout) do
    receive do
      {:sent, :server_entity_create, data, _verdict} ->
        {:ok, guid, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, type, _} = PacketReader.read_bits(reader, 6)
        if guid == unit, do: type, else: entity_type_sent(unit, timeout)

      {:sent, _op, _data, _verdict} ->
        entity_type_sent(unit, timeout)
    after
      timeout -> nil
    end
  end
end
