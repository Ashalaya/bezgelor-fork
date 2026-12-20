defmodule BezgelorWorld.Handler.StuckHandlerTest do
  @moduledoc """
  ClientStuck from the client's Stuck window (/stuck). Its third choice, `RecallDeath` (action 3,
  the "free suicide" unstuck), casts the client's own spell (52577) in the zone, refused with a
  System chat line where `/c stuck` is (`BezgelorWorld.Zone.UnstuckHooks`). Player reports 142
  and 233: the choice did nothing.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Handler.StuckHandler
  alias BezgelorWorld.Stuck.Cooldowns
  alias BezgelorWorld.Zone.{Duels, Instance, InstanceSupervisor}

  @here {100.0, 10.0, 100.0}

  setup do
    previous = Application.get_env(:bezgelor_world, :stuck)
    Application.put_env(:bezgelor_world, :stuck, wait_ms: 5_000)
    on_exit(fn -> Application.put_env(:bezgelor_world, :stuck, previous || []) end)

    world_id = 975_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    character_id = 710_000 + System.unique_integer([:positive])
    Cooldowns.clear(character_id)
    guid = EntityId.player(character_id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Stuck",
      level: 6,
      position: @here,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: character_id,
      name: "Stuck",
      class: 1,
      race: 1,
      level: 6,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: world_id,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter({world_id, 1}, player, character, self())

    # The connection's state as the handler sees it. No character id: there is no bind point
    # to look up (`Recall.destination/1`), so no database is needed.
    state = %Connection{
      connection_type: :world,
      session_data: %{
        in_world: true,
        entity_guid: guid,
        world_id: world_id,
        instance_id: 1,
        character_name: "Stuck"
      }
    }

    {:ok, zone: {world_id, 1}, guid: guid, state: state}
  end

  defp client_stuck(action, cast_id) do
    PacketWriter.new()
    |> PacketWriter.write_bits(action, 3)
    |> PacketWriter.write_bits(cast_id, 32)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # The handler's reply: the opcodes sent and the text of every System chat line.
  defp reply(state, action, cast_id) do
    case StuckHandler.handle(client_stuck(action, cast_id), state) do
      {:reply_multi_world_encrypted, packets, _state} ->
        {Enum.map(packets, &elem(&1, 0)),
         for({:server_chat, payload} <- packets, do: chat_text(payload))}

      {:ok, _state} ->
        {[], []}
    end
  end

  defp chat_text(payload) do
    {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, _from, r} = PacketReader.read_bits(r, 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  # The unstuck casts player `guid` has under way in the zone.
  defp unstuck_casts(zone, guid) do
    case :sys.get_state(zone_pid(zone)).player_info[guid] do
      %{caster: caster} -> BezgelorWorld.Zone.UnstuckHooks.pending(caster)
      _ -> []
    end
  end

  # Puts player `guid` in an active duel. Every creature tick (250 ms) works out again who is in
  # combat, from the creatures' threat lists and the duels, so a guid only put in
  # `players_in_combat` is out of combat again at the next tick.
  defp fight(zone, guid) do
    opponent = guid + 1

    duel = %{
      id: 1,
      challenger: guid,
      opponent: opponent,
      names: %{guid => "Stuck", opponent => "Opponent"},
      character_ids: %{guid => 1, opponent => 2},
      faction: 167,
      phase: :active,
      requested_at: 0,
      accepted_at: 0,
      started_at: 0,
      center: @here,
      flag: nil,
      outside: MapSet.new(),
      timers: %{}
    }

    :sys.replace_state(zone_pid(zone), fn s ->
      duels = %{
        Duels.new()
        | duels: %{1 => duel},
          by_player: %{guid => 1, opponent => 1},
          next_id: 2
      }

      s
      |> Map.put(:duels, duels)
      |> Map.put(:players_in_combat, MapSet.put(s.players_in_combat, guid))
    end)
  end

  # The System chat lines the zone sent to the player's connection (this test process).
  defp zone_lines do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}} ->
        if opcode == ServerChat.opcode(),
          do: [chat_text(payload) | zone_lines()],
          else: zone_lines()
    after
      200 -> []
    end
  end

  # The cast itself needs the spell tables: test/stuck/unstuck_zone_test.exs starts it from this handler.
  test "action 3 (RecallDeath) is answered in the zone, not with the /c stuck wait", ctx do
    assert reply(ctx.state, 3, 41) == {[], []}
    assert Instance.stuck_cancel(ctx.zone, ctx.guid) == :none
  end

  test "action 3 while dead is refused with a System chat line, and no cast starts", ctx do
    guid = ctx.guid

    :sys.replace_state(zone_pid(ctx.zone), fn s ->
      put_in(s.player_info[guid].ghost, %{guid: 1})
    end)

    _ = zone_lines()
    assert reply(ctx.state, 3, 42) == {[], []}
    assert zone_lines() == ["You cannot use the Stuck window's resurrect while dead."]
    assert unstuck_casts(ctx.zone, ctx.guid) == []
  end

  test "action 3 in combat is refused with a System chat line, and no cast starts", ctx do
    fight(ctx.zone, ctx.guid)

    _ = zone_lines()
    assert reply(ctx.state, 3, 43) == {[], []}
    assert zone_lines() == ["You cannot use the Stuck window's resurrect in combat."]
    assert unstuck_casts(ctx.zone, ctx.guid) == []
  end
end
