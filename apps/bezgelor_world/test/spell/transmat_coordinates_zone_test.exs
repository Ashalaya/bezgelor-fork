defmodule BezgelorWorld.Spell.TransmatCoordinatesZoneTest do
  @moduledoc """
  The Transmat Coordinates items through the path a game client takes (issue 916): ClientItemUse
  bytes into `ItemUseHandler`, the cast run by a real zone instance, the packets the zone sends the
  player and what the character keeps.

  Illium Transmat Coordinates (Item2 42829, ItemSpecial 8144) casts Spell4 70867, whose one effect
  is AddSpell (type 57, Spell4Effects 181283) of 70865 "Teleport - Dominion - Illium" (Spell4Base
  47769). Thayd Transmat Coordinates (Item2 42828, ItemSpecial 8143) casts 70866, AddSpell
  (Spell4Effects 181282) of 70864 "Teleport - Exiles - Thayd" (Spell4Base 47768). Both items have
  one charge (MaxCharges 1).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Collections, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{AbilityPackets, PacketWriter}
  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @illium_coordinates 42_829
  @thayd_coordinates 42_828
  @illium_teleport 70_865
  @thayd_teleport 70_864

  defp character_with(item_id, faction_id) do
    {_account, character} = account_with_character(%{race: 1, faction_id: faction_id, level: 20})

    {:ok, _item} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: item_id,
        container_type: :bag,
        bag_index: 0,
        slot: 0,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert()

    character
  end

  # Enters a fresh zone instance.
  defp enter(character) do
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 20,
      position: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(
        {world_id, 1},
        entity,
        Map.put(character, :appearance, nil),
        fake_connection()
      )

    %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: guid
      }
    }
  end

  # Forwards every packet the zone sends the player to the test.
  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # ClientItemUse of the item in bag slot `slot`: CastingId, Location, TargetUnitId, TargetLocation, Position.
  defp use_item(state, slot, casting_id) do
    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(casting_id)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    ItemUseHandler.handle(packet, state)
  end

  defp collect(ms) do
    until = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      receive do
        {:sent, op, data} -> {op, data}
      after
        max(until - System.monotonic_time(:millisecond), 0) -> :done
      end
    end)
    |> Enum.take_while(&(&1 != :done))
  end

  defp drain, do: collect(300)

  defp cast_results(sent), do: for({:server_spell_cast_result, data} <- sent, do: data)

  defp item_left?(character, item_id),
    do: Repo.get_by(InventoryItem, character_id: character.id, item_id: item_id) != nil

  test "Illium Transmat Coordinates teaches the Illium teleport, for good, at Ability slot 504" do
    character = character_with(@illium_coordinates, 166)
    state = enter(character)
    drain()

    assert {:ok, _} = use_item(state, 0, 201)
    sent = collect(2_000)

    assert cast_results(sent) == []
    # The item is used up, and the teleport is the character's.
    refute item_left?(character, @illium_coordinates)
    assert @illium_teleport in Collections.get_character_spells(character.id)

    # The client is told at once: the teleport's ability item at slot 504 and its spell.
    for packet <- AbilityPackets.transmat_unlock_packets(character, @illium_teleport),
        do: assert(packet in sent)

    # A click on slot 504 is the Illium teleport (Spell4Base 47769); it is there at the next login too.
    assert CastSpellHandler.ability_at(state.session_data, 504) == 47_769
    assert 47_769 in AbilityPackets.transmat_abilities(character)
  end

  test "Thayd Transmat Coordinates teaches the Thayd teleport, for good, at Ability slot 503" do
    character = character_with(@thayd_coordinates, 167)
    state = enter(character)
    drain()

    assert {:ok, _} = use_item(state, 0, 202)
    sent = collect(2_000)

    assert cast_results(sent) == []
    refute item_left?(character, @thayd_coordinates)
    assert @thayd_teleport in Collections.get_character_spells(character.id)

    for packet <- AbilityPackets.transmat_unlock_packets(character, @thayd_teleport),
        do: assert(packet in sent)

    assert CastSpellHandler.ability_at(state.session_data, 503) == 47_768
    assert 47_768 in AbilityPackets.transmat_abilities(character)
  end
end
