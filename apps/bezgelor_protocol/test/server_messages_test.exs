defmodule BezgelorProtocol.ServerMessagesTest do
  @moduledoc """
  The reader of server messages, against two independent things: the golden messages of the Python bot kit
  (tools/botkit), which say what every field holds, and the encoders.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{BitStream, ClientMessages, Opcode, PacketWriter, ServerMessages}

  @vectors Path.expand("../../../tools/botkit/tests/golden/vectors.json", __DIR__)
  @external_resource @vectors

  # Where the two name the same thing differently. A field the bot's reader leaves out is nil here.
  @names %{
    "entity_send_update_interval_ms" => "update_interval_ms",
    "server_cast_id" => "cast_id",
    "primary_target_id" => "target_id",
    "owner_unit_id" => "owner_id",
    "looter_unit_id" => "looter_id",
    "loot_unit_id" => "unit_id",
    "rest_bonus" => "rest",
    "objective_index" => "index",
    "bag_index" => "index",
    "stack_count" => "count",
    "combat_result" => "result",
    "entity_type" => "type",
    "faction1" => "faction",
    "from_name" => "from",
    "from_character_id" => "from_id",
    "time_until_rez_ms" => "wait_ms",
    "time_until_wake_here_ms" => "wake_here_ms",
    "time_until_force_rez_ms" => "force_ms"
  }

  # Not read, or given in another form (tested below)
  @left_out ~w(unknown create_flags display_info outfit_info faction2 objective_id signature_bonus threat_level reason
               rez_health mask timer flags chat_id from_realm root_spell4_id parent_spell4_id explosion title pitch type
               guid.reason slots commands details abilities show_rez_flags)

  defp vectors, do: @vectors |> File.read!() |> Jason.decode!() |> Map.fetch!("server")

  test "every field of the golden messages reads as the bot kit reads it" do
    checked =
      for %{"opcode" => opcode, "hex" => hex, "expect" => expect} <- vectors(),
          name = ServerMessages.name(opcode) do
        message = ServerMessages.decode(opcode, Base.decode16!(hex, case: :lower))
        assert is_map(message), "#{name}: #{inspect(message)}"

        for {path, expected} <- expect, value = value(message, path), value != :left_out do
          assert same?(value, expected),
                 "#{name}.#{path}: #{inspect(value)} instead of #{inspect(expected)}"

          {name, path}
        end
      end

    assert length(checked) >= 30
    assert length(List.flatten(checked)) >= 80
  end

  # "items.0.amount", "stats.0", "properties.7" ([base, value]: the value)
  defp value(message, path) do
    parts = String.split(path, ".")
    if Enum.any?(parts, &(&1 in @left_out)), do: :left_out, else: dig(message, parts)
  end

  defp dig(value, []), do: value

  defp dig(list, [index | rest]) when is_list(list),
    do: list |> Enum.at(String.to_integer(index)) |> dig(rest)

  defp dig(%{} = map, [key | rest]) do
    case Integer.parse(key) do
      {number, ""} ->
        map |> Map.fetch!(number) |> dig(rest)

      :error ->
        name = Map.get(@names, key, key)
        names = Map.new(map, fn {k, v} -> {to_string(k), v} end)
        if Map.has_key?(names, name), do: dig(names[name], rest), else: :left_out
    end
  end

  defp same?(value, [_base, expected]) when is_float(value), do: value == expected
  defp same?(value, expected) when is_tuple(value), do: Tuple.to_list(value) == expected

  defp same?(value, expected) when is_atom(value) and is_binary(expected),
    do: to_string(value) == expected

  defp same?(value, expected), do: value == expected

  test "the types, the action set and the positions, which the two give in different forms" do
    by_name = Enum.group_by(vectors(), &ServerMessages.name(&1["opcode"]))

    decode = fn v ->
      ServerMessages.decode(v["opcode"], Base.decode16!(v["hex"], case: :lower))
    end

    for v <- by_name[:server_entity_create] do
      assert decode.(v).type == v["expect"]["entity_type"]
    end

    [creature, player, _loot] = Enum.map(by_name[:server_entity_create], decode)
    assert creature.position == {3939.0, -687.5, -5247.5}
    assert creature.yaw == 1.5
    assert player.position == {4110.5, -658.25, -5145.75}

    [set] = Enum.map(by_name[:server_action_set], decode)
    assert set.abilities == %{0 => 18_309, 1 => 37_968}

    [movement] = Enum.map(by_name[:server_entity_command], decode)

    assert {:path, %{points: [{1.0, 2.0, 3.0}, {4.0, 5.0, 6.0}], speed: 4.0}} =
             Enum.at(movement.commands, 2)

    # A SetPosition follows the path: the last one counts
    assert movement.position == {10.5, 20.25, 30.75}

    [loot] = Enum.map(by_name[:server_loot_notify], decode)
    assert [2, 0] = Enum.map(loot.items, & &1.type)
  end

  test "a message cut short is an error, not a crash, and one nobody reads is nil" do
    for %{"opcode" => opcode, "hex" => hex} <- vectors(),
        ServerMessages.name(opcode),
        byte_size(hex) > 8 do
      bytes = Base.decode16!(hex, case: :lower)
      assert ServerMessages.decode(opcode, binary_part(bytes, 0, 2)) in [:error]
    end

    assert ServerMessages.decode(Opcode.to_integer(:server_hello), <<1, 2, 3>>) == nil
  end

  describe "what the encoders write" do
    defp written(%module{} = packet) do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      ServerMessages.decode(module.opcode(), PacketWriter.to_binary(writer))
    end

    alias BezgelorProtocol.Packets.World, as: W

    test "a spell's hits: who, how much, and whether it killed" do
      hit = fn unit, damage, killed ->
        %{
          unit_id: unit,
          combat_result: 1,
          effects: [
            %{
              spell4_effect_id: 1,
              effect_unique_id: 2,
              damage: %{
                adjusted_damage: damage,
                shield_absorb_amount: 3,
                killed_target: killed,
                combat_result: 1
              }
            },
            %{spell4_effect_id: 3, effect_unique_id: 4}
          ]
        }
      end

      go =
        written(%W.ServerSpellGo{
          server_unique_id: 9,
          target_infos: [hit.(100, 45, false), hit.(101, 60, true)]
        })

      assert %{cast_id: 9, targets: [a, b]} = go
      assert %{unit_id: 100, hits: [%{damage: 45, shield: 3, killed: false, result: 1}]} = a
      assert %{unit_id: 101, hits: [%{damage: 60, killed: true}]} = b
    end

    test "hits that land after the cast" do
      hit = %{adjusted_damage: 13, shield_absorb_amount: 2, killed_target: true, multi_hit: %{adjusted_damage: 4}}

      announced =
        written(%W.ServerSpellEffectResultAnnounce{
          server_unique_id: 9,
          spell4_effect_id: 500,
          target_id: 100,
          results: [hit, %{adjusted_damage: 7}]
        })

      assert %{cast_id: 9, targets: [%{unit_id: 100, hits: [a, b]}]} = announced
      assert %{damage: 13, shield: 2, killed: true} = a
      assert %{damage: 7, killed: false} = b
    end

    test "a cast and its telegraphs" do
      start =
        written(%W.ServerSpellStart{
          server_unique_id: 7,
          spell4_id: 1234,
          caster_id: 50,
          primary_target_id: 60,
          field_position: {1.0, 2.0, 3.0},
          yaw: 0.5,
          initial_positions: [%{unit_id: 50, position: {0.0, 0.0, 0.0}, yaw: 0.0}],
          telegraph_positions: [
            %{telegraph_id: 77, attached_unit_id: 50, position: {4.0, 5.0, 6.0}, yaw: 1.5}
          ]
        })

      assert %{
               cast_id: 7,
               spell4_id: 1234,
               caster_id: 50,
               target_id: 60,
               position: {1.0, 2.0, 3.0},
               yaw: 0.5
             } = start

      assert start.telegraphs == [
               %{telegraph_id: 77, unit_id: 50, position: {4.0, 5.0, 6.0}, yaw: 1.5}
             ]
    end

    test "a group: the invitation and who is in it" do
      member = fn id, name ->
        %{
          identity: {1, id},
          flags: 5,
          index: id,
          character: %{name: name, class: 1, race: 3, level: 12, faction: 167}
        }
      end

      invite =
        written(%W.ServerGroupInviteReceived{
          group_id: 8,
          inviter_index: 1,
          members: [%{name: "One"}, %{name: "Two"}]
        })

      assert %{group_id: 8, from: "Two"} = invite

      group = %{
        id: 8,
        flags: 0,
        members: [member.(1, "One"), member.(2, "Two")],
        max_size: 5,
        loot_rule: 0,
        loot_rule_threshold: 0,
        loot_threshold: 0,
        harvest_rule: 0,
        leader: {1, 2}
      }

      assert %{group_id: 8, joiner_id: 2, leader_id: 2, members: [one, two]} =
               written(%W.ServerGroupJoin{target: {1, 2}, group: group})

      assert %{character_id: 1, name: "One", level: 12, class: 1} = one
      assert %{character_id: 2, name: "Two", index: 2} = two

      assert %{member: %{name: "Two"}} =
               written(%W.ServerGroupMemberAdd{group_id: 8, member: member.(2, "Two")})

      assert %{character_id: 2} = written(%W.ServerGroupRemove{group_id: 8, target: {1, 2}})
    end

    test "every type of unit the server sends, up to the faction after the model" do
      passengers = [%{seat_type: 1, seat_position: 0, unit_id: 5}]

      for type <- [0, 3, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 18, 19, 20, 23, 24, 32] do
        unit =
          written(%W.ServerEntityCreate{
            guid: 77,
            entity_type: type,
            creature_id: 1234,
            character_id: 9,
            name: "Someone",
            guild_name: "Some Guild",
            guild_ids: [1, 2],
            bones: [0.5, 1.5],
            passengers: passengers,
            pet_name: "Rowsdower",
            stats: [{0, 0, 500}, {2, 1, 100.0}],
            properties: [{7, 600.0, 650.0}],
            position: {1.0, 2.0, 3.0},
            faction1: 219
          })

        assert %{guid: 77, type: ^type, faction: 219, position: {1.0, 2.0, 3.0}} = unit
        assert unit.stats == %{0 => 500, 2 => 100.0}
        assert unit.properties == %{7 => 650.0}
        if type in [20, 23], do: assert(%{name: "Someone", guild_name: "Some Guild"} = unit.model)
        if type not in [15, 20, 23], do: assert(unit.model.creature_id == 1234)
      end
    end

    test "a line of chat with every kind of link in it still says which unit spoke" do
      models = [
        {0, {:bit, 1}},
        {1, {:u32, 5}},
        {4, {:item_id, 5}},
        {5, {:quest_id, 5}},
        {6, {:archive_article, 5}},
        {8, {:item_full, %{charge_amounts: [1.0, 2.0], rune_slot_item2_ids: [1, 2, 3]}}},
        {9, {:item_guid, 5}},
        {10, {:nav_point, 1, 2.0, 3.0}}
      ]

      for {type, model} <- models do
        formats = [%{type: type, start: 0, stop: 3, model: model}]
        line = %W.Chat.ServerChat{channel_type: 4, from_id: 3, from_name: "Someone", text: "Look", unit_id: 4242}
        assert %{unit_id: 4242, text: "Look", channel: 4} = written(%{line | formats: formats ++ formats})
      end
    end

    test "a vendor's stock and a bag's moves" do
      items = [
        %{index: 0, item_id: 500, category_index: 1},
        %{index: 1, item_id: 501, category_index: 1}
      ]

      categories = [%{index: 1, localised_text_id: 9}]

      assert %{
               guid: 3,
               items: [%{index: 0, item_id: 500}, %{index: 1, item_id: 501}],
               buy_multiplier: 2.0
             } =
               written(%W.ServerVendorItemsUpdated{
                 guid: 3,
                 items: items,
                 categories: categories,
                 buy_price_multiplier: 2.0
               })

      assert %{moves: [%{guid: 4, location: 1, index: 12}]} =
               written(%W.ServerItemMove{guid: 4, location: :inventory, bag_index: 12})
    end

    test "what a character carries when it enters" do
      items = [%{guid: 1, item_id: 99, location: :inventory, bag_index: 4, stack_count: 3}]

      assert %{
               items: [%{guid: 1, item_id: 99, location: 1, index: 4, count: 3}],
               money: %{1 => 250},
               xp: 1000
             } =
               written(%W.ServerPlayerCreate{inventory: items, money: %{1 => 250}, xp: 1000})
    end
  end

  test "a walking client's message reads back as the server reads it" do
    payload = ClientMessages.walk(1234, {1.0, 2.0, 3.0}, {7.0, 0.0, 0.0}, 0.5)
    {[time, 3], r} = BitStream.take(BitStream.new(payload), [32, 32])
    assert time == 1234

    assert {[2, {1.0, 2.0, 3.0}, false, 8, {7.0, +0.0, +0.0}, false, 14, {0.5, +0.0, +0.0}], _} =
             BitStream.take(r, [5, :vector, :flag, 5, :half_vector, :flag, 5, :vector])
  end

  test "the stream reads fields of any width across bytes" do
    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(5, 3)
      |> PacketWriter.write_bits(0x1_2345_6789_ABCD, 49)
      |> PacketWriter.write_wide_string(String.duplicate("é", 200))
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_float32(2.5)

    r = BitStream.new(PacketWriter.to_binary(writer))

    assert {[5, 0x1_2345_6789_ABCD, text, true, 2.5], _} =
             BitStream.take(r, [3, 49, :string, :flag, :float])

    assert text == String.duplicate("é", 200)

    for skip <- 1..60 do
      {_, skipped} = BitStream.take(r, [{:skip, skip}])
      {_, read} = BitStream.read(r, skip)
      assert BitStream.read(skipped, 40) == BitStream.read(read, 40)
    end

    assert catch_throw(BitStream.read(BitStream.new(<<1>>), 9)) == :eof
  end
end
