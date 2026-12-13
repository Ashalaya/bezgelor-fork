defmodule BezgelorProtocol.Packets.World.HazardPacketsTest do
  use ExUnit.Case, async: true
  import Bitwise

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}

  defp bytes(packet) do
    {:ok, w} = packet.__struct__.write(packet, PacketWriter.new())
    PacketWriter.to_binary(w)
  end

  test "ServerHazardAction: hazard 14 bits, action 3 bits" do
    # 190 = 0b00000010111110, Remove = 1: bits 0-13 then 14-16.
    <<v::little-unsigned-24>> =
      bytes(%ServerHazardAction{hazard_id: 190, action: ServerHazardAction.remove()})

    assert (v &&& 0x3FFF) == 190
    assert (v >>> 14 &&& 0x7) == 1
  end

  test "ServerHazardList: a count, then each hazard's 196 bits" do
    h =
      ServerHazardList.hazard(
        hazard_id: 190,
        type: 1,
        meter: 12.0,
        max: 100,
        current_threshold: 1,
        proc_spell4_id: 50_276
      )

    bin = bytes(%ServerHazardList{hazards: [h]})
    # 32 + 14 + 3 + 32 + 32 + 32 + 18 + 32 + 32 + 5 = 232 bits, 29 bytes.
    assert byte_size(bin) == 29
    <<count::little-unsigned-32, rest::bitstring>> = bin
    assert count == 1
    <<a::little-unsigned-16, _::bitstring>> = rest
    assert (a &&& 0x3FFF) == 190
    assert byte_size(bytes(%ServerHazardList{hazards: []})) == 4
  end
end
