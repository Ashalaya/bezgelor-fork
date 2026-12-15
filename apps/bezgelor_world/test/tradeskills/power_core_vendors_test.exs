defmodule BezgelorWorld.Tradeskills.PowerCoreVendorsTest do
  @moduledoc """
  The vendors that sell power cores sell ones the crafting window can use.

  The client's core picker (`CraftingLib.GetAvailablePowerCores`, native `0x14059c630`) lists
  only items of Item2Category 143 (the Reloaded cores, Item2Type 527). The Weak Quartz,
  Sapphire, Diamond, Chrysalus and Starshard cores (31461-31465, category 109, type 206) that
  the archived vendor lists sell are flagged deprecated in Item2 and never appear in the picker,
  so a crafter who bought them still had no core for a novice recipe. The five Weak cores of
  category 143 (84106-84110) carry a vendor price in the client and are added to every vendor
  that sold the old ones (`designed_vendor_stock.json`).

  The vendors are found in the vendor stock data (`vendor_stock.json`, as `Store` loads it), not
  in the served shop: a vendor never offers a retired item (Item2 flag 0x4000, which the old
  cores carry), so the shop no longer lists them. What each of those vendors offers is still read
  from the served shop.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Crafting.Circuit
  alias BezgelorWorld.Vendor

  # Weak Ferrocite, Coranium, Exogen, Ignium and Dynamic Power Core => the client's price (copper)
  @weak_cores %{84_106 => 10, 84_107 => 50, 84_108 => 250, 84_109 => 1250, 84_110 => 6250}

  # The deprecated Weak cores of the archived lists (Weak Quartz ... Weak Starshard)
  @old_weak_cores [31_461, 31_462, 31_463, 31_464, 31_465]

  # The Item2Category the client's core picker accepts
  @picker_category 143

  defp vendors_of_old_cores do
    for %{creature_id: creature} = inventory <- Store.list(:vendor_inventories),
        Enum.any?(inventory.items, &(&1.item_id in @old_weak_cores)),
        do: {creature, served_shop(creature)}
  end

  defp served_shop(creature) do
    assert {:ok, shop} = Vendor.stock(creature), "vendor #{creature}"
    shop
  end

  defp picker_lists?(item_id) do
    match?({:ok, %{category_id: @picker_category}}, Store.get(:items, item_id))
  end

  test "the Weak cores of category 143 are power cores the circuit craft and the client accept" do
    for item <- Map.keys(@weak_cores) do
      assert picker_lists?(item), "item #{item}"
      assert Circuit.power_core?(item), "item #{item}"
    end

    refute Enum.any?(@old_weak_cores, &picker_lists?/1)
  end

  test "every vendor that sells the old Weak cores also sells the five the crafting window lists" do
    vendors = vendors_of_old_cores()
    assert length(vendors) >= 13

    for {creature, shop} <- vendors do
      offered = Enum.map(shop.items, & &1.item_id)

      for item <- Map.keys(@weak_cores) do
        assert Enum.count(offered, &(&1 == item)) == 1, "vendor #{creature}: item #{item}"
      end

      assert Enum.map(shop.items, & &1.index) == Enum.to_list(1..length(shop.items))
    end
  end

  test "each costs the client's vendor price in credits" do
    for {item, copper} <- @weak_cores do
      assert Enum.filter(Vendor.buy_price(item), fn {currency, _} -> currency != 0 end) == [
               {1, copper}
             ]
    end
  end
end
