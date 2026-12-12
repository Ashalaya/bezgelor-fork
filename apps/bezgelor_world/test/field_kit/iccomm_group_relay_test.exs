defmodule BezgelorWorld.Handler.ICCommGroupRelayTest do
  @moduledoc """
  Group ICComm channels (BezgelorWorld.Handler.FieldKitHandler): opened only for a player in a group,
  with the same id for every member, and a message relayed to the sender's group members only, with
  the sender's name.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ICComm
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Handler.FieldKitHandler
  alias BezgelorWorld.WorldManager

  @sender 9_450_001
  @member 9_450_002
  @bystander 9_450_003
  @everyone [@sender, @member, @bystander]

  setup do
    test = self()

    for cid <- @everyone do
      connection = spawn_link(fn -> connection(test, cid) end)
      :ok = WorldManager.register_session(cid, cid, "Relay#{cid}", connection)
      Manager.player_online(cid, member(cid, connection))
    end

    on_exit(fn ->
      group = Manager.group_id(@sender)

      for cid <- @everyone do
        if group, do: Manager.leave_group(cid, group)
        Manager.player_offline(cid)
        WorldManager.unregister_session(cid)
      end

      Manager.sync()
    end)

    :ok
  end

  defp member(cid, connection) do
    %{
      name: "Relay#{cid}",
      faction: 167,
      race: 1,
      class: 1,
      sex: 0,
      level: 3,
      path: 0,
      guid: EntityId.player(cid),
      connection: connection,
      world_id: 426,
      world_zone_id: 647,
      instance_id: 1,
      position: {0.0, 0.0, 0.0},
      health: 600,
      health_max: 600
    }
  end

  defp connection(test, cid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_ic_comm_directed_message, data}} ->
        send(test, {:relayed, cid, data})

      _ ->
        :ok
    end

    connection(test, cid)
  end

  defp state(cid), do: %{session_data: %{character_id: cid, character_name: "Relay#{cid}"}}

  defp join(cid, name) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(ICComm.channel_type(:group), 3)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.to_binary()

    FieldKitHandler.join(payload, state(cid))
  end

  defp send_message(cid, channel_id, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(channel_id, 64)
      |> PacketWriter.write_bits(7, 32)
      |> PacketWriter.write_string(text)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    {:reply_world_encrypted, :server_ic_comm_message_result, reply, _} =
      FieldKitHandler.message(payload, state(cid))

    r = PacketReader.new(reply)
    {:ok, _id, r} = PacketReader.read_bits(r, 64)
    {:ok, 7, r} = PacketReader.read_bits(r, 32)
    {:ok, result, _} = PacketReader.read_bits(r, 4)
    result
  end

  defp relayed(acc \\ []) do
    receive do
      {:relayed, cid, data} ->
        r = PacketReader.new(data)
        {:ok, id, r} = PacketReader.read_bits(r, 64)
        {:ok, text, r} = PacketReader.read_string(r)
        {:ok, sender, _} = PacketReader.read_wide_string(r)
        relayed([{cid, id, text, sender} | acc])
    after
      200 -> Enum.sort(acc)
    end
  end

  test "a player in no group is refused with NoGroup" do
    {:reply_world_encrypted, :server_ic_comm_channel_join_result, payload, _} =
      join(@sender, "EldanUI")

    r = PacketReader.new(payload)
    {:ok, 2, r} = PacketReader.read_bits(r, 3)
    {:ok, result, _} = PacketReader.read_bits(r, 4)
    assert result == ICComm.join_result(:no_group)
  end

  test "group members get the same channel id; a message reaches the other members only" do
    {:ok, _} = Manager.form_group([@sender, @member], @sender)
    Manager.sync()

    {:reply_world_encrypted, :server_ic_comm_channel_join, a, _} = join(@sender, "EldanUI")
    {:reply_world_encrypted, :server_ic_comm_channel_join, b, _} = join(@member, "EldanUI")
    assert a == b
    r = PacketReader.new(a)
    {:ok, 2, r} = PacketReader.read_bits(r, 3)
    {:ok, channel_id, _} = PacketReader.read_bits(r, 64)

    assert send_message(@sender, channel_id, "cd:38017:20.0") == ICComm.message_result(:sent)
    assert relayed() == [{@member, channel_id, "cd:38017:20.0", "Relay#{@sender}"}]

    # Too long, and nothing goes out.
    too_long = String.duplicate("x", 1_025)
    assert send_message(@sender, channel_id, too_long) == ICComm.message_result(:invalid_text)
    assert relayed() == []
  end

  test "more than 30 messages in 10 seconds are throttled" do
    {:ok, _} = Manager.form_group([@sender, @member], @sender)
    Manager.sync()
    id = FieldKitHandler.group_channel_id("EldanUI")

    state =
      Enum.reduce(1..30, state(@sender), fn _, st ->
        payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(id, 64)
          |> PacketWriter.write_bits(1, 32)
          |> PacketWriter.write_string("x")
          |> PacketWriter.write_wide_string("")
          |> PacketWriter.to_binary()

        {:reply_world_encrypted, _, _, st} = FieldKitHandler.message(payload, st)
        st
      end)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(id, 64)
      |> PacketWriter.write_bits(1, 32)
      |> PacketWriter.write_string("x")
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    {:reply_world_encrypted, _, reply, _} = FieldKitHandler.message(payload, state)
    r = PacketReader.new(reply)
    {:ok, _, r} = PacketReader.read_bits(r, 64)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, result, _} = PacketReader.read_bits(r, 4)
    assert result == ICComm.message_result(:throttled)
  end
end
