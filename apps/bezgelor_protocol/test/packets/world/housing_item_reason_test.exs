defmodule BezgelorProtocol.Packets.World.HousingItemReasonTest do
  @moduledoc """
  Putting decor from the bags into the housing crate (`BezgelorWorld.Housing.add_item_to_crate/2`) takes
  the item with reason `:housing`, and giving it back after a failed crate add uses it too. The reason
  table had no `:housing`, so building the ServerItemDelete (or ServerItemStackCountUpdate) raised a
  FunctionClauseError and closed the player's world connection (15 times on production in a week).

  The value is ItemUpdateReason HousingCrate, 0x18: the client lists a HousingCrate reason
  (Item.CodeEnumItemUpdateReason, right after Trade 0x17), and NexusForever's ItemUpdateReason gives it 0x18.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{NetworkItem, ServerItemDelete, ServerItemStackCountUpdate}

  @housing_crate 0x18

  test "the housing reason is ItemUpdateReason HousingCrate" do
    assert NetworkItem.reason(:housing) == @housing_crate
  end

  test "ServerItemDelete with the housing reason is written" do
    {:ok, writer} =
      ServerItemDelete.write(%ServerItemDelete{guid: 10, reason: :housing}, PacketWriter.new())

    <<10::little-64, reason_bits::8>> = PacketWriter.to_binary(writer)
    assert (reason_bits &&& 0x3F) == @housing_crate
  end

  test "ServerItemStackCountUpdate with the housing reason is written" do
    packet = %ServerItemStackCountUpdate{guid: 10, stack_count: 2, reason: :housing}
    assert {:ok, _writer} = ServerItemStackCountUpdate.write(packet, PacketWriter.new())
  end
end
