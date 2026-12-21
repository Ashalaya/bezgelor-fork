defmodule BezgelorProtocol.Packets.World.ServerEntityVisualUpdateTest do
  @moduledoc """
  ServerEntityVisualUpdate (0x0905) read back field by field (`read/1`), for the tests that check
  what a player is sent when their look changes (a DisguiseOutfit, a costume).

  The writer and the reader are two sides of one layout; what settles the layout is the client's
  own parser (`test/client_oracle/inventory_packets_test.exs`, `ServerEntityVisualUpdate (0x0905)`),
  which accepts what `write/2` writes.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate

  # The Delivery Worker's Uniform's look (Creature2OutfitInfo 10465: head 7921 in slot 3, chest
  # 7922 in slot 4) over a player's gear, as the zone sends it.
  @packet %ServerEntityVisualUpdate{
    unit_id: 0x1000_0001,
    race: 1,
    sex: 0,
    creature_id: 0,
    display_info: 0,
    outfit_info: 0,
    item_color_set_id: 0,
    unknown6: false,
    item_visuals: [{3, 7_921, 0, 0}, {4, 7_922, 0, 0}, {1, 12_345, 7, 0xFFFF_FFFF}]
  }

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "reads the unit, the look and every item visual the writer wrote" do
    packet = @packet

    assert {:ok, ^packet, _reader} =
             ServerEntityVisualUpdate.read(PacketReader.new(encode(packet)))
  end

  test "a message with no visuals reads back with an empty list" do
    packet = %{@packet | item_visuals: []}

    assert {:ok, ^packet, _reader} =
             ServerEntityVisualUpdate.read(PacketReader.new(encode(packet)))
  end

  test "a truncated payload is an error, not a shorter message" do
    data = encode(@packet)

    assert {:error, _} =
             ServerEntityVisualUpdate.read(
               PacketReader.new(binary_part(data, 0, byte_size(data) - 2))
             )
  end
end
