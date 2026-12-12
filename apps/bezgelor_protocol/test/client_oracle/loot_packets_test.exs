defmodule BezgelorProtocol.ClientOracle.LootPacketsTest do
  @moduledoc """
  The loot family's server messages (and the PinataLoot entity and tag owner
  fields of ServerEntityCreate), checked against the client's parser:
  accepted whole, rejected when cut short, and the values the client decoded
  (its unpacked struct) are the ones we sent.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    LootItem,
    ServerChannelUpdateLoot,
    ServerEntityCreate,
    ServerLootBindOnPickup,
    ServerLootCanLoot,
    ServerLootGrant,
    ServerLootNotification,
    ServerLootNotify,
    ServerLootRemove,
    ServerLootRoll,
    ServerLootWinner,
    ServerUnitTagOwner
  }

  @corpse 0x0100_0042
  @pinata 0x0100_0101
  @player 0x2000_0011
  @character 0x0000_0001_2345_6789

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)

    if byte_size(payload) > 0,
      do: assert({:error, _} = ClientOracle.accepts?(opcode, cut(payload)))

    {:ok, %{struct: struct}} = ClientOracle.unpack(opcode, payload)
    {payload, struct}
  end

  defp h32(n), do: <<n::little-32>> |> Base.encode16(case: :lower)
  defp h64(n), do: <<n::little-64>> |> Base.encode16(case: :lower)

  defp item(attrs \\ []) do
    struct!(
      %LootItem{
        loot_unit_id: @pinata,
        type: :static_item,
        item_id: 7311,
        amount: 3,
        can_loot: true,
        requires_roll: false,
        only_master_lootable: false,
        explosion: false,
        roll_time: 60_000,
        random_circuit_data: 0x1122_3344_5566_7788,
        random_glyph_data: 0x0A0B_0C0D,
        item_quality2_id: 4,
        master_list: []
      },
      attrs
    )
  end

  # The client's unpacked ServerLootWinner head: LootUnitId, pad, then the
  # LootRoll (RealmId, pad, Id u64, Value, pad).
  defp roll_hex(realm, id, value),
    do: h32(@pinata) <> h32(0) <> h32(realm) <> h32(0) <> h64(id) <> h32(value) <> h32(0)

  # The client's unpacked LootItem (0x48 bytes): LootUnitId, Type, ItemId,
  # Amount, CanLoot, RequiresRoll, OnlyMasterLootable, Explosion, RollTime,
  # pad, RandomCircuitData (u64), RandomGlyphData, ItemQuality2Id,
  # MasterListCount, pad, MasterList pointer.
  defp item_hex(i) do
    h32(i.loot_unit_id) <>
      h32(LootItem.type_id(i.type)) <>
      h32(i.item_id) <>
      h32(i.amount) <>
      h32(LootItem.bit(i.can_loot)) <>
      h32(LootItem.bit(i.requires_roll)) <>
      h32(LootItem.bit(i.only_master_lootable)) <>
      h32(LootItem.bit(i.explosion)) <>
      h32(i.roll_time) <>
      h32(0) <>
      h64(i.random_circuit_data) <>
      h32(i.random_glyph_data) <>
      h32(i.item_quality2_id) <>
      h32(length(i.master_list))
  end

  test "ServerChannelUpdateLoot" do
    payload =
      ClientOracle.encode(ServerChannelUpdateLoot, %ServerChannelUpdateLoot{currency_id: 1, amount: 11})

    assert :ok = ClientOracle.accepts?(:server_channel_update_loot, payload)

    assert {:error, _} =
             ClientOracle.accepts?(:server_channel_update_loot, binary_part(payload, 0, byte_size(payload) - 1))
  end

  test "ServerLootNotify: two items, one with a two-identity master list" do
    items = [
      item(),
      item(
        loot_unit_id: @pinata + 1,
        type: :cash,
        item_id: 1,
        amount: 1234,
        can_loot: false,
        requires_roll: true,
        only_master_lootable: true,
        master_list: [{1, @character}, {1, @character + 1}]
      )
    ]

    {payload, struct} =
      check(:server_loot_notify, ServerLootNotify, %ServerLootNotify{
        owner_unit_id: @corpse,
        parent_unit_id: @player,
        explosion: false,
        items: items
      })

    # 32 + 32 + 1 + 32 bits, then 2 items of 324 bits, the second with 2 x 78.
    assert byte_size(payload) == div(97 + 324 * 2 + 156 + 7, 8)
    assert String.starts_with?(struct, h32(@corpse) <> h32(@player) <> h32(0) <> h32(2))
  end

  test "ServerLootNotify: no items, explosion set" do
    {_payload, struct} =
      check(:server_loot_notify, ServerLootNotify, %ServerLootNotify{
        owner_unit_id: @corpse,
        explosion: true,
        items: []
      })

    assert String.starts_with?(struct, h32(@corpse) <> h32(0) <> h32(1) <> h32(0))
  end

  test "ServerLootNotify: the OmniBits burst (owned by the player, three AccountCurrency bits, explosion set)" do
    bit = %LootItem{type: :account_currency, item_id: 6, amount: 1, can_loot: true, explosion: true}

    {_payload, struct} =
      check(:server_loot_notify, ServerLootNotify, %ServerLootNotify{
        owner_unit_id: @player,
        explosion: true,
        items: [bit, bit, bit]
      })

    assert String.starts_with?(struct, h32(@player) <> h32(0) <> h32(1) <> h32(3))
  end

  test "ServerLootGrant: owner, looter and the LootItem as the client decodes it" do
    i = item()

    {_payload, struct} =
      check(:server_loot_grant, ServerLootGrant, %ServerLootGrant{
        owner_unit_id: @corpse,
        looter_unit_id: @player,
        item: i
      })

    assert String.starts_with?(struct, h32(@corpse) <> h32(@player) <> item_hex(i))
  end

  test "ServerLootGrant with a master list" do
    i = item(master_list: [{3, @character}])

    {_payload, struct} =
      check(:server_loot_grant, ServerLootGrant, %ServerLootGrant{
        owner_unit_id: @corpse,
        looter_unit_id: @player,
        item: i
      })

    assert String.starts_with?(struct, h32(@corpse) <> h32(@player) <> item_hex(i))
  end

  test "ServerLootRoll: every action" do
    for {action, id} <- [need: 0, greed: 1, pass: 2] do
      {payload, struct} =
        check(:server_loot_roll, ServerLootRoll, %ServerLootRoll{
          loot_unit_id: @pinata,
          realm_id: 1,
          character_id: @character,
          item_id: 7311,
          action: action
        })

      assert byte_size(payload) == 20
      # The handler reads [0] loot id, [2] realm, [4..5] id, [6] item, [7] action.
      assert String.starts_with?(
               struct,
               h32(@pinata) <> h32(0) <> h32(1) <> h32(0) <> h64(@character) <> h32(7311) <> h32(id)
             )
    end
  end

  test "ServerLootWinner: a need winner and two other rolls" do
    winner = {1, @character, ServerLootWinner.roll_value(:need, 87)}

    {_payload, struct} =
      check(:server_loot_winner, ServerLootWinner, %ServerLootWinner{
        loot_unit_id: @pinata,
        winner: winner,
        item_id: 7311,
        other_rolls: [
          {1, @character + 1, ServerLootWinner.roll_value(:greed, 99)},
          {1, @character + 2, ServerLootWinner.roll_value(:need, 12)}
        ]
      })

    # [0] loot id, LootRoll at [2] (realm, pad, id u64, value, pad), [8] item, [9] count.
    assert String.starts_with?(
             struct,
             roll_hex(1, @character, 187) <> h32(7311) <> h32(2)
           )
  end

  test "ServerLootWinner: everyone passed (no winner, no rolls) and a no-roll award" do
    {_p, struct} =
      check(:server_loot_winner, ServerLootWinner, %ServerLootWinner{
        loot_unit_id: @pinata,
        winner: {0, 0, 0},
        item_id: 7311
      })

    assert String.starts_with?(struct, roll_hex(0, 0, 0) <> h32(7311) <> h32(0))

    {_p, struct} =
      check(:server_loot_winner, ServerLootWinner, %ServerLootWinner{
        loot_unit_id: @pinata,
        winner: {1, @character, ServerLootWinner.no_roll()},
        item_id: 7311
      })

    assert String.starts_with?(struct, roll_hex(1, @character, 0xFFFFFFFF) <> h32(7311))
  end

  test "ServerLootRemove and ServerLootCanLoot: one unit id" do
    {payload, struct} =
      check(:server_loot_remove, ServerLootRemove, %ServerLootRemove{owner_unit_id: @corpse})

    assert payload == <<@corpse::little-32>>
    assert String.starts_with?(struct, h32(@corpse))

    {payload, struct} =
      check(:server_loot_can_loot, ServerLootCanLoot, %ServerLootCanLoot{loot_unit_id: @pinata})

    assert payload == <<@pinata::little-32>>
    assert String.starts_with?(struct, h32(@pinata))
  end

  test "ServerLootNotification: another player's loot" do
    {payload, struct} =
      check(:server_loot_notification, ServerLootNotification, %ServerLootNotification{
        loot_unit_id: @pinata,
        item_id: 7311,
        amount: 2,
        looter_unit_id: @player,
        type: :static_item,
        random_circuit_data: 0x55,
        random_glyph_data: 0x66,
        item_quality2_id: 3
      })

    assert byte_size(payload) == 36

    assert String.starts_with?(
             struct,
             h32(@pinata) <>
               h32(7311) <>
               h32(2) <> h32(@player) <> h32(0) <> h32(0) <> h64(0x55) <> h32(0x66) <> h32(3)
           )
  end

  test "ServerLootBindOnPickup" do
    {payload, struct} =
      check(:server_loot_bind_on_pickup, ServerLootBindOnPickup, %ServerLootBindOnPickup{
        loot_unit_id: @pinata
      })

    assert payload == <<0::32, @pinata::little-32>>
    assert String.starts_with?(struct, h32(0) <> h32(@pinata))
  end

  test "ServerUnitTagOwner (0x093E): unit, tag owner, group" do
    {payload, struct} =
      check(:server_unit_tag_owner, ServerUnitTagOwner, %ServerUnitTagOwner{
        unit_id: @corpse,
        tag_owner_unit_id: @player,
        group_tag_owner: 0x0000_0002_0000_0007
      })

    assert payload == <<@corpse::little-32, @player::little-32, 0x0000_0002_0000_0007::little-64>>
    assert struct == h32(@corpse) <> h32(@player) <> h64(0x0000_0002_0000_0007)

    # Untagging: both zero.
    {_p, struct} =
      check(:server_unit_tag_owner, ServerUnitTagOwner, %ServerUnitTagOwner{unit_id: @corpse})

    assert struct == h32(@corpse) <> h32(0) <> h64(0)
  end

  test "ServerEntityCreate: a PinataLoot entity (type 18)" do
    create =
      ServerEntityCreate.pinata_loot(@pinata, %{
        creature_id: 17512,
        item_id: 7311,
        item_count: 2,
        loot_type: 0,
        position: {4380.0, -717.0, -5315.0}
      })

    {_payload, _struct} = check(:server_entity_create, ServerEntityCreate, create)

    # Cash (LootType 2, ItemId = CurrencyType 1).
    cash = %{create | item_id: 1, item_count: 57, loot_type: 2, creature_id: 19830}
    check(:server_entity_create, ServerEntityCreate, cash)

    # With its model: the copper pinata creature's Creature2DisplayInfo (26461),
    # which the client stores at +0x118 of the message (DisplayInfo, 17 bits) and
    # looks up as the unit's model (0x14047c210; 0 leaves the unit without one).
    {_payload, struct} = check(:server_entity_create, ServerEntityCreate, %{cash | display_info: 26_461})
    assert binary_part(struct, 0x118 * 2, 8) == h32(26_461)
  end

  test "ServerEntityCreate: tag owner fields on a creature" do
    create = %ServerEntityCreate{
      guid: @corpse,
      entity_type: 0,
      creature_id: 2370,
      stats: [{0, 0, 100}, {10, 0, 3}],
      position: {1.0, 2.0, 3.0},
      unit_tag_owner: @player,
      group_tag_owner: 0x0000_0002_0000_0007
    }

    {payload, _struct} = check(:server_entity_create, ServerEntityCreate, create)

    # Same packet with zero tags differs only in those 96 bits.
    plain = ClientOracle.encode(ServerEntityCreate, %{create | unit_tag_owner: 0, group_tag_owner: 0})
    assert byte_size(plain) == byte_size(payload)
    assert plain != payload
  end

  test "the PinataLoot type id" do
    assert ServerEntityCreate.pinata_loot_type() == 18
  end
end
