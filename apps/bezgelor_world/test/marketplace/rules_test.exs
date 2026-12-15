defmodule BezgelorWorld.Marketplace.RulesTest do
  @moduledoc """
  The auction house's listing fee against the client's own:
  `MarketplaceLib.GetItemAuctionCost` (WildStar64 `0x140760820`) calls
  `0x1403e01c0`, which takes GameFormula 1049 (25%, at least 100 copper) of the
  item's vendor sell price (ItemInfo +0x58, the first sell entry), truncates it,
  raises it to the minimum, and only then multiplies by the stack count.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Marketplace.Rules

  # Issue 915: the fee taken must be the one the window shows.
  test "the fee is what the client shows: 25% of the vendor sell price, per item, times the stack" do
    # Serviceable Steel Psyblade: value 3,024, sells to a vendor for 453.
    # The window showed 1s 13c; the server took 7s 56c (25% of the value).
    assert Rules.listing_fee(12_774, 1) == 113

    # Laundry Lines (Single Line, Pants, & Shirt), a stack of 40: sells for 1,058 each.
    # The window showed 1g 5s 60c (264 a line); the server took 7g 5s 60c.
    assert Rules.listing_fee(15_891, 40) == 10_560
  end

  test "the minimum of 100 copper is per item, before the stack is counted" do
    assert Rules.listing_fee(0, 40, sell: 10) == 4_000
    assert Rules.listing_fee(0, 1, sell: 0) == 100
    assert Rules.listing_fee(0, 3, sell: 1_000) == 750
  end
end
