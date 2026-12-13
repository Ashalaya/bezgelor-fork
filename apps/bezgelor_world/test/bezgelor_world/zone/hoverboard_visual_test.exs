defmodule BezgelorWorld.Zone.HoverboardVisualTest do
  @moduledoc """
  A hoverboard is drawn as the pilot's item visual in ItemSlot.Mount (65): the summon sends it, and every
  later full visual update of the rider (a gear change, a costume, a new look) has to carry it too, or the
  board vanishes while it is ridden (issue 1310: "sometimes disappears while being ridden").
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.EquipmentRefresh
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # [PMOUNT] Summon Spell - Hoverboard - Flux: SummonMount, UnitVehicle 411, pilot ItemDisplay 6976.
  @flux 38_544
  @flux_display 6976
  @item_slot_mount 65
  @pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 961_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {_account, character} = account_with_character()
    {:ok, zone: {world_id, 1}, character: character}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp character_map(character) do
    %{
      id: character.id,
      account_id: character.account_id,
      name: character.name,
      race: 1,
      sex: 0,
      class: 1,
      level: 10,
      faction_id: 167
    }
  end

  defp enter(zone, character) do
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 10,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, character_map(character), connection())
    guid
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp mounted?({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    match?(%{mount: %{}}, state.player_info[guid])
  end

  defp wait_until(check, left \\ 5_000) do
    cond do
      check.() -> :ok
      left <= 0 -> flunk("the condition never held")
      true -> Process.sleep(50) && wait_until(check, left - 50)
    end
  end

  defp drain do
    receive do
      {:sent, _, _} -> drain()
    after
      200 -> :ok
    end
  end

  defp next_visual_update(timeout \\ 5_000) do
    receive do
      {:sent, :server_entity_visual_update, data} -> data
      {:sent, _, _} -> next_visual_update(timeout)
    after
      timeout -> flunk("no visual update came")
    end
  end

  test "a visual refresh while riding a hoverboard still carries the board", %{
    zone: zone,
    character: character
  } do
    guid = enter(zone, character)
    Instance.cast_spell(zone, guid, %{spell4_id: @flux})
    wait_until(fn -> mounted?(zone, guid) end)
    drain()

    Instance.refresh_visuals(zone, guid)

    plain = EquipmentRefresh.visual_update(guid, character_map(character))

    expected =
      encode(%{
        plain
        | item_visuals: plain.item_visuals ++ [{@item_slot_mount, @flux_display, 0, 0}]
      })

    assert next_visual_update() == expected
  end

  test "a visual refresh on foot carries no board", %{zone: zone, character: character} do
    guid = enter(zone, character)
    drain()

    Instance.refresh_visuals(zone, guid)

    expected =
      encode(
        %ServerEntityVisualUpdate{} =
          EquipmentRefresh.visual_update(guid, character_map(character))
      )

    assert next_visual_update() == expected
  end
end
