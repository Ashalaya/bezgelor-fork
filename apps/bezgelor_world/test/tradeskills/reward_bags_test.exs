defmodule BezgelorWorld.Crafting.RewardBagsTest do
  @moduledoc """
  Reward bags through the paths a player takes (reports 508 and 1041): a Challenger's Gear Bag chosen in the
  Challenge Log and opened from the bags, and a Satchel of OmniBits taken from the account inventory and
  opened. Opening either must give its contents or keep the bag; it must never take the bag and leave
  nothing the player can see (the builds of the reports rolled both into crafting materials in the supply
  satchel).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.AccountItems
  alias BezgelorWorld.{Inventory, SupplySatchel}
  alias BezgelorWorld.Account.{Currencies, Items}
  alias BezgelorWorld.Crafting.{LootBags, Salvage}
  alias BezgelorWorld.Rewards.{TrackRules, Tracks}

  # The bags of the reports: Challenger's Gear Bag: Implant and Shoulders, levels 6 and 14
  @reported_bags [85_152, 85_155, 85_163, 85_166]
  # AccountItem 181 grants Item2 84947, the Satchel of OmniBits
  @satchel_account_item 181
  @satchel 84_947
  # Esper, level 10 (report 508)
  @esper 7

  setup do: esper()

  defp esper do
    {account, character} = account_with_character(class: @esper, level: 10)
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    %{ctx: ctx, c: %{id: character.id, name: character.name, level: 10}, cid: character.id}
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp item(cid, item_id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  defp use_loot_bag(c, %{location: location, index: index, id: guid}),
    do: Salvage.use_item(c, %{location: location, bag_index: index, item_guid: guid})

  # A character who is offered `bag`, and the Challenge track row that offers it. Which of its equal rows a
  # track offers goes by the character's id, so one character in two or three is not offered a given bag.
  defp offered(bag) do
    1..100
    |> Stream.map(fn _ -> esper() end)
    |> Enum.find_value(fn who -> if(offer = offered_row(who.cid, bag), do: {who, offer}) end) ||
      flunk("none of 100 characters is offered bag #{bag}")
  end

  defp offered_row(cid, bag) do
    for track <- Map.values(TrackRules.tracks()),
        track.type == 3,
        row <- TrackRules.select_rows(track, cid),
        {%{type: 0, id: id}, choice} <- Enum.with_index(row.choices),
        id == bag,
        reduce: nil do
      nil -> {track, row, choice}
      found -> found
    end
  end

  for bag <- @reported_bags do
    test "a Challenger's Gear Bag (#{bag}) chosen in the Challenge Log opens into gear for the character" do
      bag = unquote(bag)
      {%{ctx: ctx, c: c, cid: cid}, {track, row, choice}} = offered(bag)

      {:ok, _} = Tracks.add_points(ctx, track.id, 1_200, :challenge)
      {_packets, effects} = Tracks.claim(ctx, row.id, choice)
      assert :items_changed in effects
      assert count(cid, bag) == 1

      before = cid |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id)

      assert {:ok, _packets, [{gear, 1}]} = use_loot_bag(c, item(cid, bag))
      assert count(cid, bag) == 0
      assert count(cid, gear) == 1
      refute gear in before
      assert {:ok, %{type_id: type}} = BezgelorData.Store.get(:items, gear)
      refute LootBags.container_type?(type)
      assert SupplySatchel.load(cid) == %{}
    end
  end

  test "the 1,200-point Lesser Rune Cache opens into a rune and can only be used once", %{
    ctx: ctx,
    c: c,
    cid: cid
  } do
    track = TrackRules.get(17)
    row = track |> TrackRules.select_rows(cid) |> List.last()
    assert %{type: 0, id: 84_699} = Enum.at(row.choices, 1)

    {:ok, _} = Tracks.add_points(ctx, track.id, 1_200, :challenge)
    {_packets, effects} = Tracks.claim(ctx, row.id, 1)
    assert :items_changed in effects
    cache = item(cid, 84_699)

    assert {:ok, _, [{rune, 1}]} = use_loot_bag(c, cache)
    assert rune in 78_240..78_255
    assert count(cid, 84_699) == 0
    assert {:error, :no_item} = use_loot_bag(c, cache)
    assert count(cid, rune) == 1
    assert SupplySatchel.load(cid) == %{}
  end

  test "a Satchel of OmniBits taken from the account inventory never vanishes when opened", %{
    ctx: ctx,
    c: c,
    cid: cid
  } do
    {:ok, row} = AccountItems.add(ctx.account_id, @satchel_account_item)
    {_packets, effects} = Items.take(ctx, row.id)
    assert :items_changed in effects
    assert count(cid, @satchel) == 1

    omnibits = Currencies.balances(ctx.account_id)[LootBags.omnibit()] || 0

    case use_loot_bag(c, item(cid, @satchel)) do
      {:ok, _packets, _yield} ->
        assert count(cid, @satchel) == 0
        assert (Currencies.balances(ctx.account_id)[LootBags.omnibit()] || 0) > omnibits

      {:error, _reason} ->
        assert count(cid, @satchel) == 1
    end

    assert SupplySatchel.load(cid) == %{}
  end
end
