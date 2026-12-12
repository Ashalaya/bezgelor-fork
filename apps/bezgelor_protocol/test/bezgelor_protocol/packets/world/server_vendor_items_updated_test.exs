defmodule BezgelorProtocol.Packets.World.ServerVendorItemsUpdatedTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated

  # The client multiplies a vendor's buy prices by the first multiplier and sell values by the
  # second (the moduledoc; the oracle test reads them back from the client's struct).
  test "the buy multiplier is written before the sell multiplier" do
    packet = %ServerVendorItemsUpdated{
      guid: 7,
      categories: [],
      items: [],
      buy_price_multiplier: 1.0,
      sell_price_multiplier: 0.25
    }

    {:ok, w} = ServerVendorItemsUpdated.write(packet, PacketWriter.new())

    assert <<7::little-32, 0::little-32, 0::little-32, 1.0::little-float-32,
             0.25::little-float-32, _flags::binary>> = PacketWriter.to_binary(w)
  end
end
