defmodule BezgelorWorld.Marketplace.ListingFeeTest do
  @moduledoc """
  The auction listing fee is the one `MarketplaceLib.GetItemAuctionCost` shows:
  GameFormula 1049 (25%, at least 100 copper) of the item's sell price, per item,
  times the stack (no database).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Marketplace.Rules

  # Serviceable Steel Psyblade: power level 12, quality 2, Psyblade type 1.4, sell 453
  @psyblade 12_774
  # Laundry Lines (Single Line, Pants, & Shirt): power level 28, quality 2, type 0.6, sell 1058
  @laundry_lines 15_891

  test "a single item is charged the fee the window shows (25% of its sell price)" do
    # the window showed 1s 13c (113); the buy value (3024) is not the base
    assert Rules.listing_fee(@psyblade, 1) == 113
  end

  test "a stack is charged the fee the window shows for the stack, per item then times the stack" do
    # the window showed 1g 5s 60c (10560) for 40: 40 x trunc(1058 x 0.25) = 40 x 264
    assert Rules.listing_fee(@laundry_lines, 40) == 10_560
  end

  test "only the credits part of a sell price counts; an item that sells for another currency pays the minimum" do
    assert Rules.credits([{1, 453}, {0, 0}]) == 453
    assert Rules.credits([{5, 1250}, {0, 0}]) == 0
    assert Rules.credits([{5, 1250}, {1, 40}]) == 40
    # the minimum (100) is per item, before the stack is counted
    assert Rules.listing_fee(@psyblade, 3, sell: 0) == 300
    assert Rules.listing_fee(@psyblade, 3, sell: 453) == 339
  end
end
