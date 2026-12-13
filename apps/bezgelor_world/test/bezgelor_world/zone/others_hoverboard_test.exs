defmodule BezgelorWorld.Zone.OthersHoverboardTest do
  @moduledoc """
  Another player's hoverboard (issue 1817: "other players' hoverboards are not shown, so they appear to just
  hover"). A hoverboard is drawn as its pilot's item visual in ItemSlot.Mount (65), not by the mount unit's
  model (NexusForever `MountEntity.OnPassengerAdd`: `player.AddVisual(ItemSlot.Mount, PilotDisplayInfo)`).
  NexusForever keeps that visual in the player's visual set, so the player's ServerEntityCreate for a viewer who
  comes later carries it (`WorldEntity.BuildEntityCreatePacket`, `ItemVisuals`).

  A second player B must see A's board both when A mounts in front of B and when B comes into view of A, who is
  already riding: the mount unit, A seated in it, and the board in A's visuals.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.EquipmentRefresh
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, Mounts}

  # [PMOUNT] Summon Spell - Hoverboard - Flux: SummonMount, UnitVehicle 411, pilot ItemDisplay 6976.
  @flux 38_544
  @flux_display 6976
  @item_slot_mount 65
  @pos {1000.0, 10.0, 1000.0}
  # Well outside the players' view range (config `player_view`, 200 m).
  @far {3000.0, 10.0, 3000.0}

  setup do
    world_id = 962_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {_account, a} = account_with_character()
    {_account, b} = account_with_character()
    {:ok, zone: {world_id, 1}, a: a, b: b}
  end

  # A connection that forwards what the zone sends it, tagged with `tag`.
  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, tag, opcode, data})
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

  defp enter(zone, character, tag, position) do
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 10,
      position: position,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, character_map(character), connection(tag))
    guid
  end

  defp state({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id))

  defp mount_up(zone, guid) do
    Instance.cast_spell(zone, guid, %{spell4_id: @flux})
    wait_until(fn -> match?(%{mount: %{}}, state(zone).player_info[guid]) end)
    state(zone).player_info[guid].mount
  end

  defp wait_until(check, left \\ 5_000) do
    cond do
      check.() -> :ok
      left <= 0 -> flunk("the condition never held")
      true -> Process.sleep(50) && wait_until(check, left - 50)
    end
  end

  # Everything sent to `tag` until the zone is quiet, oldest first; the rest is dropped.
  defp collect(tag, acc \\ []) do
    receive do
      {:sent, ^tag, opcode, data} -> collect(tag, [{opcode, data} | acc])
      {:sent, _other, _opcode, _data} -> collect(tag, acc)
    after
      500 -> Enum.reverse(acc)
    end
  end

  defp drain do
    receive do
      {:sent, _, _, _} -> drain()
    after
      200 -> :ok
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # A ServerEntityCreate carries the entity clock (`time`), which the test cannot know: equal to `expected` in
  # every bit but those of the clock (the bits that differ between the packet written with time 0 and with
  # every time bit set).
  defp same_create?(data, %ServerEntityCreate{} = expected) do
    low = encode(%{expected | time: 0})
    high = encode(%{expected | time: 0xFFFF_FFFF})

    byte_size(data) == byte_size(low) and
      [:binary.bin_to_list(data), :binary.bin_to_list(low), :binary.bin_to_list(high)]
      |> Enum.zip()
      |> Enum.all?(fn {d, l, h} ->
        mask = bnot(bxor(l, h)) &&& 0xFF
        (bxor(d, l) &&& mask) == 0
      end)
  end

  # A's ServerEntityCreate as the zone has A now, with `extra` item visuals.
  defp player_create(zone, guid, extra) do
    s = state(zone)
    entity = s.entities[guid]

    create =
      s.player_info[guid].character
      |> ServerEntityCreate.from_character(%{
        position: entity.position,
        rotation: entity.rotation,
        health: entity.health,
        max_health: entity.max_health,
        dead: entity.health == 0
      })
      |> Map.put(:group_id, 0)

    %{create | visible_items: create.visible_items ++ extra}
  end

  defp creates(packets), do: for({:server_entity_create, data} <- packets, do: data)

  defp assert_sees_ride(packets, zone, a, mount) do
    board = [{@item_slot_mount, @flux_display, 0, 0}]
    [mount_create, _command] = Mounts.introduce(mount)

    assert Enum.any?(creates(packets), &same_create?(&1, mount_create)),
           "B was not sent the mount unit with A in its pilot seat"

    assert Enum.any?(creates(packets), &same_create?(&1, player_create(zone, a, board))),
           "B was not sent A with the board (ItemSlot.Mount #{@flux_display}) in A's visuals"

    refute Enum.any?(creates(packets), &same_create?(&1, player_create(zone, a, []))),
           "B was sent A without the board"
  end

  test "B sees the board when A mounts a hoverboard in front of B", %{zone: zone, a: a, b: b} do
    a_guid = enter(zone, a, :a, @pos)
    _b_guid = enter(zone, b, :b, @pos)
    drain()

    mount = mount_up(zone, a_guid)
    packets = collect(:b)

    mount_guid = mount.guid

    assert {:server_vehicle_passenger_add, _} =
             Enum.find(packets, &match?({:server_vehicle_passenger_add, _}, &1)),
           "B was not told A boarded the mount"

    # The mount as it appears: no passengers, no faction yet, the default birth sequence.
    appearing = %{
      hd(Mounts.introduce(mount))
      | passengers: [],
        create_flags: 0x01,
        faction1: 0,
        faction2: 0
    }

    assert Enum.any?(creates(packets), &same_create?(&1, appearing)),
           "B was not sent the mount unit #{mount_guid}"

    board =
      EquipmentRefresh.visual_update(
        state(zone),
        a_guid,
        state(zone).player_info[a_guid].character
      )

    assert {:server_entity_visual_update, encode(board)} in packets
  end

  test "B who enters near A, already riding, sees the board", %{zone: zone, a: a, b: b} do
    a_guid = enter(zone, a, :a, @pos)
    mount = mount_up(zone, a_guid)
    drain()

    _b_guid = enter(zone, b, :b, @pos)
    assert_sees_ride(collect(:b), zone, a_guid, mount)
  end

  test "B who comes into view of A, already riding, sees the board", %{zone: zone, a: a, b: b} do
    a_guid = enter(zone, a, :a, @pos)
    b_guid = enter(zone, b, :b, @far)
    mount = mount_up(zone, a_guid)
    drain()

    Instance.player_moved(zone, b_guid, @pos, {0.0, 0.0, 0.0})
    # The zone's once-a-second view sync, now (the move is a cast; this call follows it).
    :ok = Instance.sync_player_views(zone)
    assert_sees_ride(collect(:b), zone, a_guid, mount)
  end
end
