defmodule BezgelorProtocol.FriendshipIdTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Friendship, as: F

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "a stored friendship stays permanent from login through removal" do
    friend = %{id: 1, identity: {1, 10}, type: 0}
    assert <<1::little-16, id::little-64, _::binary>> = encode(%F.List{friends: [friend]})
    assert id >= 0x0001_0000_0000_0000
    assert <<^id::little-64, _::binary>> = encode(%F.Add{friend: friend})
    assert <<^id::little-64, _::binary>> = encode(%F.SetNote{id: 1, note: "hello"})
    assert <<^id::little-64, _::binary>> = encode(%F.TypeUpdate{id: 1, type: 4})
    assert <<1, ^id::little-64, 42::little-32>> = encode(%F.LocationUpdate{locations: [{1, 42}]})
    assert <<^id::little-64>> = encode(%F.Remove{id: 1})
    refute encode(%F.Remove{id: 2}) == encode(%F.Remove{id: 1})
    assert <<1::little-64>> = encode(%F.InviteRemove{id: 1})
  end
end
