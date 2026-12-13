defmodule BezgelorWorld.Marketplace.AuctionableTest do
  @moduledoc """
  What the server lets onto the auction house follows the client's `Item:IsAuctionable()`
  (WildStar64.exe 1.7.8.16042, 0x14041cc50): not an item that vanishes on logout or on a
  zone change (Item2 flags 0x40, 0x80), not a bind-on-pickup item (bind flags 0x08), not a
  retired one (flags 0x4000). No database.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Marketplace.Rules

  # Thickhide Grips: armor, bind on equip (bind flags 16), flags 0
  @sellable 7061
  # Lemon-Aid: flags 0xC0 (destroyed on logout and on zone), bind flags 0
  @destroyed_on_logout 28_008
  # Common Dye Bag: bind flags 8 (bind on pickup)
  @dye_bag 83_632
  # Iron Chunk: flags 0x4001, retired
  @iron_chunk 12_542

  test "a bind-on-equip piece of armor can be listed" do
    assert Rules.auctionable?(%{item_id: @sellable})
  end

  test "an item destroyed on logout or on a zone change cannot be listed" do
    refute Rules.auctionable?(%{item_id: @destroyed_on_logout})
  end

  test "a bind-on-pickup item, a bound row and a retired item cannot be listed" do
    refute Rules.auctionable?(%{item_id: @dye_bag})
    refute Rules.auctionable?(%{item_id: @sellable, bound: true})
    refute Rules.auctionable?(%{item_id: @iron_chunk})
  end
end
