defmodule BezgelorProtocol.TransmatCoordinatesTest do
  @moduledoc """
  A taught Transmat Coordinates teleport is an ability item at its fixed Ability slot
  (Thayd, Spell4Base 47768, slot 503; Illium, 47769, slot 504), at login and when a
  Transmat Coordinates item teaches it, whatever order the two were learned in.
  The Recall list (RecallFrame.lua) reads these from the ability book.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Collections
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerItemAdd

  # AddSpell rows of Transmat Coordinates 70866 (Thayd) and 70867 (Illium).
  @thayd 70864
  @illium 70865

  setup do
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp item(character, base, slot) do
    AbilityPackets.encode(%ServerItemAdd{
      guid: 0x7000_0000_0000 + character.id * 1_000 + slot,
      item_id: base,
      location: :ability,
      bag_index: slot,
      stack_count: 1,
      durability: 0.0
    })
  end

  test "a taught Illium teleport is an ability item at slot 504 at login", %{character: character} do
    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")

    packets = AbilityPackets.initial_packets(character)

    assert item(character, 47769, 504) in packets
  end

  test "learned Illium then Thayd: each keeps its slot (Illium 504, Thayd 503) at login", %{
    character: character
  } do
    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")
    {:ok, _} = Collections.learn_character_spell(character.id, @thayd, "spell")

    packets = AbilityPackets.initial_packets(character)

    assert item(character, 47769, 504) in packets
    assert item(character, 47768, 503) in packets
  end

  test "learned Illium then Thayd: learning Thayd sends Thayd at 503 and leaves Illium's 504", %{
    character: character
  } do
    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")
    {:ok, _} = Collections.learn_character_spell(character.id, @thayd, "spell")

    packets = AbilityPackets.transmat_unlock_packets(character, @thayd)

    assert item(character, 47768, 503) in packets
    refute item(character, 47769, 504) in packets
    refute item(character, 47768, 504) in packets
  end

  test "a cast from slot 504 is the Illium teleport once it is learned, and nothing before (issue 916)", %{
    character: character
  } do
    session = %{character_id: character.id}

    assert BezgelorProtocol.Handler.CastSpellHandler.ability_at(session, 504) == nil

    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")

    assert BezgelorProtocol.Handler.CastSpellHandler.ability_at(session, 504) == 47769
    assert BezgelorProtocol.Handler.CastSpellHandler.ability_at(session, 503) == nil
  end

  # The ServerAbilityBook entries of a packet list: `{spell4_base_id, tier, spec_index}`.
  defp book_entries(packets) do
    {:server_ability_book, data} = List.keyfind(packets, :server_ability_book, 0)
    {:ok, count, reader} = PacketReader.read_uint32(PacketReader.new(data))

    {entries, _reader} =
      Enum.map_reduce(1..count//1, reader, fn _, r ->
        {:ok, base, r} = PacketReader.read_bits(r, 18)
        {:ok, tier, r} = PacketReader.read_bits(r, 4)
        {:ok, spec, r} = PacketReader.read_bits(r, 3)
        {{base, tier, spec}, r}
      end)

    entries
  end

  describe "the book entry is sent for every action set (the client reads the current set's)" do
    # The Recall list (RecallFrame.lua) shows Thayd or Illium only for an entry of
    # AbilityBook.GetAbilitiesList(Misc) that is active in the current action set. The client keeps one
    # entry per set for a spell without the tag DoesNotUseSpecIndex, and the teleports' Spell4 lack it.
    test "at login a taught Illium teleport is active in sets 0 to 3, a taught Thayd teleport too",
         %{
           character: character
         } do
      {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")
      {:ok, _} = Collections.learn_character_spell(character.id, @thayd, "spell")

      entries = book_entries(AbilityPackets.initial_packets(character))

      for base <- [47768, 47769], spec <- 0..3 do
        assert {base, 1, spec} in entries
      end
    end

    test "a teleport not taught is not in the book", %{character: character} do
      {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")

      entries = book_entries(AbilityPackets.initial_packets(character))

      assert Enum.filter(entries, fn {base, _tier, _spec} -> base == 47768 end) == []
    end

    test "learning Illium in play sends its book entry for sets 0 to 3 after the item", %{
      character: character
    } do
      {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")

      packets = AbilityPackets.transmat_unlock_packets(character, @illium)

      assert Enum.sort(book_entries(packets)) == for(spec <- 0..3, do: {47769, 1, spec})

      assert Enum.map(packets, &elem(&1, 0)) == [
               :server_item_add,
               :server_spell_update,
               :server_ability_book
             ]
    end

    test "a book re-sent in play keeps the teleports, in every set", %{character: character} do
      {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")
      state = AbilityPackets.spec_state(character)

      book = AbilityPackets.book_packet(character, [], state)

      for spec <- 0..3,
          do: assert(%{spell4_base_id: 47769, tier: 1, spec_index: spec} in book.spells)
    end
  end
end
