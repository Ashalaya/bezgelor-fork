defmodule BezgelorProtocol.SocialTimeTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{Friendship, Guild}

  test "guild roster timestamps are offsets from now, with zero for online" do
    for {age, offset} <- [{2.5, -2.5}, {0.0, 0.0}] do
      member = %{
        identity: {1, 7},
        rank: 1,
        name: "Test",
        sex: 0,
        class: 1,
        path: 0,
        level: 5,
        last_logout_days: age,
        note: ""
      }

      reader =
        PacketWriter.new()
        |> Guild.member(member)
        |> PacketWriter.to_binary()
        |> PacketReader.new()

      {:ok, _, reader} = PacketReader.read_bits(reader, 14 + 64 + 32)
      {:ok, "Test", reader} = PacketReader.read_wide_string(reader)
      {:ok, _, reader} = PacketReader.read_bits(reader, 2 + 32 * 3)
      assert {:ok, ^offset, _} = PacketReader.read_float32(reader)
    end
  end

  test "account last-online updates point into the past" do
    packet = %Friendship.AccountLastOnlineUpdate{account_id: 7, days: 0.25}
    {:ok, writer} = Friendship.AccountLastOnlineUpdate.write(packet, PacketWriter.new())
    assert <<7::little-32, -0.25::little-float-32>> = PacketWriter.to_binary(writer)
  end
end
