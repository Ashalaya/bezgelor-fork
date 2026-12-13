defmodule BezgelorWorld.Handler.ReplayLevelHandlerTest do
  @moduledoc """
  Replaying a level-up (ClientReplayLevelRequest 0x07A5, one uint32, the level): the client's
  `GameLib.ReplayLevelUp(level)`, which the Level Up Unlocks window's replay button calls, asks the
  server to play that level's effect again. NexusForever's `ClientReplayLevelHandler` casts Spell4Base
  53378 ("Animation, PFX and Sounds displayed at level up") at tier `level - 1`, as the level up itself does.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{PacketReader, PacketRegistry, PacketWriter}
  alias BezgelorWorld.Handler.ReplayLevelHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @position {100.0, 0.0, 100.0}
  @player_level 5

  setup do
    world_id = 952_000 + System.unique_integer([:positive])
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
      level: @player_level,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{
      id: id,
      name: "P#{id}",
      race: 1,
      sex: 0,
      class: 1,
      level: @player_level,
      faction_id: 167
    }

    :ok = Instance.enter(zone, entity, character, connection(id))

    %{
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: EntityId.player(id)
      }
    }
  end

  defp payload(level) do
    PacketWriter.new() |> PacketWriter.write_bits(level, 32) |> PacketWriter.to_binary()
  end

  # The Spell4 ids the zone started for a connection in the next half second.
  defp started(tag) do
    receive do
      {^tag, :server_spell_start, data} ->
        {:ok, _id, r} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4, _} = PacketReader.read_bits(r, 18)
        [spell4 | started(tag)]

      {^tag, _other, _data} ->
        started(tag)
    after
      500 -> []
    end
  end

  # Spell4Base 53378 at tier `level - 1`: 77398 at level 2.
  defp visual(level), do: BezgelorData.Abilities.tier_spell4(53_378, level - 1)

  test "ClientReplayLevelRequest has a handler" do
    assert PacketRegistry.lookup(:client_replay_level_request) == ReplayLevelHandler
  end

  test "the level is read as a uint32" do
    assert ReplayLevelHandler.read(payload(37)) == {:ok, 37}
    assert {:error, _} = ReplayLevelHandler.read(<<1, 2>>)
  end

  test "a level the player has reached plays its effect again", %{zone: zone} do
    mine = enter(zone, 811)
    started(811)

    {:ok, _} = ReplayLevelHandler.handle(payload(3), mine)
    assert visual(3) in started(811)

    {:ok, _} = ReplayLevelHandler.handle(payload(@player_level), mine)
    assert visual(@player_level) in started(811)
  end

  test "a level the player has not reached, or level 1, plays nothing", %{zone: zone} do
    mine = enter(zone, 812)
    started(812)

    for level <- [0, 1, @player_level + 1, 50, 4_000_000_000] do
      {:ok, _} = ReplayLevelHandler.handle(payload(level), mine)
    end

    assert started(812) == []
  end

  test "a message outside the world changes nothing" do
    state = %{session_data: %{}}
    assert ReplayLevelHandler.handle(payload(3), state) == {:ok, state}
  end
end
