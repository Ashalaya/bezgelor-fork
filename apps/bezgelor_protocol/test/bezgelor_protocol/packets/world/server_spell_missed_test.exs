defmodule BezgelorProtocol.Packets.World.ServerSpellMissedTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerSpellMissed

  test "cast id, count, then unit id, a 4-bit reason and a time for each target" do
    {:ok, w} =
      ServerSpellMissed.write(
        %ServerSpellMissed{
          server_unique_id: 7,
          misses: [
            %{unit_id: 0x4000_0001, reason: 0, time_ms: 0},
            %{unit_id: 9, reason: 3, time_ms: 250}
          ]
        },
        BezgelorProtocol.PacketWriter.new()
      )

    r = PacketReader.new(BezgelorProtocol.PacketWriter.to_binary(w))
    assert {:ok, 7, r} = PacketReader.read_uint32(r)
    assert {:ok, 2, r} = PacketReader.read_uint32(r)
    assert {:ok, 0x4000_0001, r} = PacketReader.read_uint32(r)
    assert {:ok, 0, r} = PacketReader.read_bits(r, 4)
    assert {:ok, 0, r} = PacketReader.read_uint32(r)
    assert {:ok, 9, r} = PacketReader.read_uint32(r)
    assert {:ok, 3, r} = PacketReader.read_bits(r, 4)
    assert {:ok, 250, _r} = PacketReader.read_uint32(r)
  end
end
