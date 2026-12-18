defmodule BezgelorWorld.DurabilityTest do
  @moduledoc "Durability, repair costs and wear: the pure rules (client formulas, designed losses)."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Durability
  alias BezgelorWorld.Durability.Wear

  # Tester's Warrior gear: a chest (armor), the Sword (weapon), the shield
  # generator (not Armor or Weapon family) and a plain stackable item.
  @chest 81359
  @sword 81346
  @shield 8534
  @stackable 987

  defp stored(id, item_id, durability \\ 100),
    do: %{id: id, item_id: item_id, durability: durability}

  describe "what has durability" do
    test "Armor and Weapon family items only" do
      assert Durability.durable?(@chest)
      assert Durability.durable?(@sword)
      refute Durability.durable?(@shield)
      refute Durability.durable?(@stackable)
      refute Durability.durable?(0)
    end

    test "broken means durable and at 0" do
      assert Durability.broken?(stored(1, @chest, 0))
      refute Durability.broken?(stored(1, @chest, 1))
      refute Durability.broken?(stored(1, @stackable, 0))
    end

    test "the client wants a fraction of the maximum" do
      assert Durability.fraction(100) == 1.0
      assert Durability.fraction(25) == 0.25
      assert Durability.fraction(-5) == 0.0
      assert Durability.fraction(250) == 1.0
    end
  end

  describe "losing durability" do
    test "death takes 5% of every durable item, never below 0" do
      items = [stored(1, @chest), stored(2, @sword, 4), stored(3, @shield), stored(4, @stackable)]

      assert [{%{id: 1}, 100, 95}, {%{id: 2}, 4, 0}] =
               Durability.lose(items, Durability.death_loss())

      assert Durability.death_loss() == 5
    end

    test "an item already at 0 doesn't change" do
      assert [] = Durability.lose([stored(1, @chest, 0)], 10)
    end

    test "damaged items are the durable ones under 100%" do
      items = [stored(1, @chest, 99), stored(2, @sword), stored(3, @stackable, 10)]
      assert [%{id: 1}] = Durability.damaged(items)
    end
  end

  describe "points (the client's Item:GetMaxDurability / GetDurability)" do
    test "the maximum is the item's power level plus 20, for Armor and Weapons only" do
      # Tester's chest and sword are power level 2, the Greatsword from Mazzu 5
      assert Durability.max_points(@chest) == 22
      assert Durability.max_points(@sword) == 22
      assert Durability.max_points(13_179) == 25
      assert Durability.max_points(@shield) == 0
      assert Durability.max_points(@stackable) == 0
    end

    test "the client rounds max x fraction, at least 1 point unless the fraction is 0" do
      assert Durability.client_points(22, 1.0) == 22
      assert Durability.client_points(22, 0.5) == 11
      assert Durability.client_points(22, 0.99) == 22
      assert Durability.client_points(22, 0.01) == 1
      assert Durability.client_points(22, 0.0) == 0
      assert Durability.client_points(0, 0.5) == 0
    end
  end

  describe "repair cost (the client's Item:GetRepairCost)" do
    test "an undamaged or undurable item costs nothing" do
      assert Durability.repair_cost(@chest, 100) == 0
      assert Durability.repair_cost(@stackable, 0) == 0
    end

    test "trunc(0.25 * missing * value + 0.5) in single precision" do
      # The chest's value is 75 copper
      assert Durability.value(@chest) == 75
      assert Durability.repair_cost(@chest, 0) == 19
      assert Durability.repair_cost(@chest, 50) == 9
      # the client shows 22 of 22 points at 99%: nothing to repair
      assert Durability.repair_cost(@chest, 99) == 0

      # The Greatsword from Mazzu: 525 copper, 25 points
      assert Durability.value(13_179) == 525
      assert Durability.repair_cost(13_179, 0) == 131
      assert Durability.repair_cost(13_179, 50) == 63
    end

    test "GameFormula 559 holds the share" do
      assert Durability.repair_share() == 0.25
    end

    test "costs add up for a repair-all" do
      items = [stored(1, @chest, 0), stored(2, @sword, 50), stored(3, @shield, 0)]
      assert Durability.repair_all_cost(items) == 19 + 11
    end

    test "single precision arithmetic, step by step" do
      # 0.25 * 0.3 = 0.075 in float32 is not 0.075 in double precision
      assert Durability.client_cost(0.25, 0.3, 1000) == 75
      assert Durability.f32(0.1) != 0.1
      assert Durability.f32(0.5) == 0.5
    end
  end

  describe "selling a damaged item (the client's Item:GetSellPrice)" do
    test "the repair cost comes off the sell price, not below 0" do
      assert Durability.sell_price(@chest, 11, 1.0, 100) == 11
      # repair 9 at 50%
      assert Durability.sell_price(@chest, 11, 1.0, 50) == 2
      # repair 19 at 0% is more than the 11 it fetches
      assert Durability.sell_price(@chest, 11, 1.0, 0) == 0
    end

    test "the vendor's multiplier applies before the deduction, truncated" do
      assert Durability.sell_price(@chest, 11, 0.5, 100) == 5
      assert Durability.sell_price(@chest, 100, 1.5, 100) == 150
    end
  end

  describe "wear from use" do
    test "the rate is 1% per 100 hits" do
      assert Wear.hits_per_percent() == 100
    end

    test "a weapon loses 1% after every N hits it lands" do
      n = Wear.hits_per_percent()

      {wear, losses} =
        Enum.reduce(1..(2 * n), {Wear.new(), []}, fn _, {wear, losses} ->
          {wear, loss} = Wear.hit(wear, :dealt)
          {wear, [loss | losses]}
        end)

      assert Enum.filter(losses, & &1) == [:weapon, :weapon]
      assert wear.dealt == 0
      assert wear.taken == 0
    end

    test "armor wears piece by piece as hits are taken" do
      n = Wear.hits_per_percent()

      losses =
        Enum.reduce(1..(3 * n), {Wear.new(), []}, fn _, {wear, acc} ->
          {wear, loss} = Wear.hit(wear, :taken)
          {wear, [loss | acc]}
        end)
        |> elem(1)
        |> Enum.filter(& &1)
        |> Enum.reverse()

      assert losses == [{:armor, 0}, {:armor, 1}, {:armor, 2}]
    end

    test "the n-th armor loss picks pieces in turn" do
      pieces = [%{slot: 0}, %{slot: 1}, %{slot: 2}]
      assert Wear.pick(pieces, 0) == %{slot: 0}
      assert Wear.pick(pieces, 4) == %{slot: 1}
      assert Wear.pick([], 3) == nil
    end
  end
end
