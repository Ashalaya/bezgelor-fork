defmodule BezgelorWorld.CreatureVisualEffectsTest do
  @moduledoc "ServerSpellVisualListAdd after a creature's create (`BezgelorData.CreatureVisualEffects`)."
  use ExUnit.Case, async: true

  alias BezgelorData.CreatureVisualEffects
  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
  alias BezgelorProtocol.PacketWriter

  test "the listed effects, without the timed ones" do
    assert CreatureVisualEffects.get(9598) == [6523]
    assert CreatureVisualEffects.get(1) == []
    assert CreatureVisualEffects.all() |> Map.values() |> Enum.all?(&(&1 != []))
  end

  # VisualEffect 21486 and 25795 attach Invisible_Despawn.m3 after a delay (2999 and 1800 ms) and
  # never end: a despawn, not a lasting look. Sent at create they made the creature vanish a few
  # seconds after it came into view (#1897: 32791, the Exo-Site N22 scientist clones).
  test "no despawn effect is listed" do
    assert CreatureVisualEffects.get(32791) == []
    for id <- [45959, 45960, 45964, 45971], do: assert(CreatureVisualEffects.get(id) == [])

    listed = CreatureVisualEffects.all() |> Map.values() |> List.flatten()
    refute Enum.any?(listed, &(&1 in [21486, 25795]))
  end

  test "the packet is a count and one bit-packed record per effect" do
    write = fn effects ->
      {:ok, writer} = ServerSpellVisualListAdd.write(%ServerSpellVisualListAdd{effects: effects}, PacketWriter.new())
      PacketWriter.to_binary(writer)
    end

    assert write.([]) == <<0::little-32>>
    effect = %{effect_id: 1, unit_id: 2, visual_effect_id: 6523}
    # 32 bits of count; then 32 + 32 + 3 * 17 + 32 + 3 * 32 = 243 bits for one record.
    assert byte_size(write.([effect])) == 4 + 31
  end

  test "the Life-Overseer's effects are his look before a fight; a unit without the mark keeps its own" do
    assert CreatureVisualEffects.until_combat?(67_522) and CreatureVisualEffects.until_combat?(69_635)
    refute CreatureVisualEffects.until_combat?(9598)
    refute CreatureVisualEffects.until_combat?(nil)
  end

  test "taking them off names the handles they were put on with (ServerSpellVisualEffectRemoveList: a count, then uint32s)" do
    alias BezgelorProtocol.CreatureView
    guid = 0x2000_0123
    [{:server_spell_visual_list_add, add}] = CreatureView.visual_effects_packet(guid, 67_522)
    [{:server_spell_visual_effect_remove_list, remove}] = CreatureView.visual_effects_remove_packet(guid, 67_522)

    <<6::little-32, handles::binary>> = remove
    handles = for <<h::little-32 <- handles>>, do: h
    assert length(handles) == 6
    # the add's first record starts with its handle, right after the count
    <<6::little-32, first::little-32, ^guid::little-32, _::bitstring>> = add
    assert first == hd(handles)
    assert CreatureView.visual_effects_remove_packet(guid, 1) == []
  end
end
