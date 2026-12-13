defmodule BezgelorProtocol.Packets.World.ItemClientPacketsTest do
  @moduledoc "Item client messages, read from bytes in NexusForever's bit-packed layout."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ClientBuybackItemFromVendor,
    ClientItemBankOperation,
    ClientItemDelete,
    ClientItemMove,
    ClientItemSplit,
    ClientVendorPurchase,
    ClientVendorSell
  }

  # NF ItemLocation.Write: Location 9 bits, BagIndex u32 (no alignment)
  defp location(w, location, bag_index),
    do: w |> PacketWriter.write_bits(location, 9) |> PacketWriter.write_uint32(bag_index)

  defp bytes(w), do: w |> PacketWriter.flush_bits() |> PacketWriter.to_binary()

  test "ClientItemBankOperation (0x00B6, the right-click): Guid u64, ToBank bit" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint64(0x1122334455667788)
      |> PacketWriter.write_bits(1, 1)
      |> bytes()

    assert byte_size(payload) == 9

    assert {:ok, %ClientItemBankOperation{guid: 0x1122334455667788, to_bank: true}, _} =
             ClientItemBankOperation.read(PacketReader.new(payload))

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint64(7)
      |> PacketWriter.write_bits(0, 1)
      |> bytes()

    assert {:ok, %ClientItemBankOperation{guid: 7, to_bank: false}, _} =
             ClientItemBankOperation.read(PacketReader.new(payload))

    assert :client_item_bank_operation = ClientItemBankOperation.opcode()
    assert BezgelorProtocol.Opcode.to_integer(:client_item_bank_operation) == 0x00B6
  end

  test "ClientItemMove: From, To" do
    payload = PacketWriter.new() |> location(1, 21) |> location(0, 16) |> bytes()
    # 2 x 41 bits
    assert byte_size(payload) == 11

    assert {:ok,
            %ClientItemMove{
              from: %{location: 1, bag_index: 21},
              to: %{location: 0, bag_index: 16}
            }, _} =
             ClientItemMove.read(PacketReader.new(payload))
  end

  test "ClientItemSplit: Guid, Location, Count" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint64(0x1234_5678_9ABC)
      |> location(1, 7)
      |> PacketWriter.write_uint32(5)
      |> bytes()

    assert {:ok,
            %ClientItemSplit{
              guid: 0x1234_5678_9ABC,
              location: %{location: 1, bag_index: 7},
              count: 5
            }, _} =
             ClientItemSplit.read(PacketReader.new(payload))
  end

  test "ClientItemDelete: From" do
    payload = PacketWriter.new() |> location(0, 15) |> bytes()

    assert {:ok, %ClientItemDelete{from: %{location: 0, bag_index: 15}}, _} =
             ClientItemDelete.read(PacketReader.new(payload))
  end

  test "ClientVendorPurchase: VendorIndex, VendorItemQty" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(7)
      |> PacketWriter.write_uint32(3)
      |> bytes()

    assert {:ok, %ClientVendorPurchase{vendor_index: 7, vendor_item_qty: 3}, _} =
             ClientVendorPurchase.read(PacketReader.new(payload))
  end

  test "ClientSellItemToVendor: ItemLocation, Quantity" do
    payload = PacketWriter.new() |> location(1, 18) |> PacketWriter.write_uint32(20) |> bytes()

    assert {:ok, %ClientVendorSell{item_location: %{location: 1, bag_index: 18}, quantity: 20}, _} =
             ClientVendorSell.read(PacketReader.new(payload))
  end

  test "ClientBuybackItemFromVendor: UniqueId" do
    payload = PacketWriter.new() |> PacketWriter.write_uint32(42) |> bytes()

    assert {:ok, %ClientBuybackItemFromVendor{unique_id: 42}, _} =
             ClientBuybackItemFromVendor.read(PacketReader.new(payload))
  end

  test "truncated payloads are rejected" do
    assert {:error, _} = ClientVendorPurchase.read(PacketReader.new(<<1, 2, 3, 4, 5>>))
    assert {:error, _} = ClientVendorSell.read(PacketReader.new(<<1, 2, 3, 4, 5, 6>>))
    assert {:error, _} = ClientItemMove.read(PacketReader.new(<<1, 2, 3, 4, 5, 6>>))
    assert {:error, _} = ClientItemSplit.read(PacketReader.new(<<1, 2, 3, 4, 5, 6, 7, 8>>))
  end
end
