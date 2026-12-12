defmodule BezgelorWorld.Handler.FieldKitHandlerTest do
  @moduledoc """
  The ICComm channel of the Field Kit (BezgelorWorld.Handler.FieldKitHandler, BezgelorWorld.FieldKit):
  joining it and only it, the per-player channel id, a request answered on that channel only,
  throttling, the client closing the channel, and pushes reaching only a player who has it open.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ICComm
  alias BezgelorWorld.FieldKit
  alias BezgelorWorld.Handler.FieldKitHandler

  setup do
    {account, character} = account_with_character()

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name
      }
    }

    {:ok, state: state, character: character}
  end

  defp join_payload(name, type \\ 1) do
    PacketWriter.new()
    |> PacketWriter.write_bits(type, 3)
    |> PacketWriter.write_bits(0, 64)
    |> PacketWriter.write_wide_string(name)
    |> PacketWriter.to_binary()
  end

  defp message_payload(channel_id, text, message_id \\ 1) do
    PacketWriter.new()
    |> PacketWriter.write_bits(channel_id, 64)
    |> PacketWriter.write_bits(message_id, 32)
    |> PacketWriter.write_string(text)
    |> PacketWriter.write_wide_string("")
    |> PacketWriter.to_binary()
  end

  defp read_join(payload) do
    r = PacketReader.new(payload)
    {:ok, type, r} = PacketReader.read_bits(r, 3)
    {:ok, id, r} = PacketReader.read_bits(r, 64)
    {:ok, name, _} = PacketReader.read_wide_string(r)
    {type, id, name}
  end

  defp read_result(payload) do
    r = PacketReader.new(payload)
    {:ok, id, r} = PacketReader.read_bits(r, 64)
    {:ok, message_id, r} = PacketReader.read_bits(r, 32)
    {:ok, result, _} = PacketReader.read_bits(r, 4)
    {id, message_id, result}
  end

  defp read_directed(payload) do
    r = PacketReader.new(payload)
    {:ok, id, r} = PacketReader.read_bits(r, 64)
    {:ok, text, r} = PacketReader.read_string(r)
    {:ok, sender, _} = PacketReader.read_wide_string(r)
    {id, Jason.decode!(text), sender}
  end

  defp open(state) do
    {:reply_world_encrypted, :server_ic_comm_channel_join, payload, state} =
      FieldKitHandler.join(join_payload(FieldKit.channel_name()), state)

    {_type, channel_id, _name} = read_join(payload)
    {channel_id, state}
  end

  test "the Field Kit channel opens with an id of this player's own; a rejoin gets the same id",
       %{
         state: state,
         character: character
       } do
    {:reply_world_encrypted, :server_ic_comm_channel_join, payload, state} =
      FieldKitHandler.join(join_payload("BezgelorFieldKit"), state)

    assert {1, channel_id, "BezgelorFieldKit"} = read_join(payload)
    assert state.session_data.field_kit.channel_id == channel_id
    assert FieldKit.connection(character.id) == self()

    {:reply_world_encrypted, _, again, _state} =
      FieldKitHandler.join(join_payload("BezgelorFieldKit"), state)

    assert {1, ^channel_id, _} = read_join(again)

    # Another player gets another id.
    {other_account, other} = account_with_character()
    other_state = %{session_data: %{account_id: other_account.id, character_id: other.id}}
    {other_id, _} = open(other_state)
    assert other_id != channel_id
  end

  test "other channels, and other channel types, are refused with BadName", %{state: state} do
    for {name, type} <- [{"SomeRaidAddon", 1}, {"BezgelorFieldKit", 3}] do
      {:reply_world_encrypted, :server_ic_comm_channel_join_result, payload, state} =
        FieldKitHandler.join(join_payload(name, type), state)

      r = PacketReader.new(payload)
      {:ok, ^type, r} = PacketReader.read_bits(r, 3)
      {:ok, result, _} = PacketReader.read_bits(r, 4)
      assert result == ICComm.join_result(:bad_name)
      refute Map.has_key?(state.session_data, :field_kit)
    end
  end

  test "a request is acknowledged and answered on the player's channel only", %{state: state} do
    {channel_id, state} = open(state)
    request = ~s({"v":1,"id":5,"op":"hello","args":{"version":"1.0.0"}})

    {:reply_multi_world_encrypted,
     [{:server_ic_comm_message_result, ack}, {:server_ic_comm_directed_message, reply}], _} =
      FieldKitHandler.message(message_payload(channel_id, request, 42), state)

    assert {^channel_id, 42, sent} = read_result(ack)
    assert sent == ICComm.message_result(:sent)

    assert {^channel_id, %{"re" => 5, "ok" => true, "data" => %{"protocol" => 1}}, "Bezgelor"} =
             read_directed(reply)
  end

  test "a malformed request is answered with an error, never dropped", %{state: state} do
    {channel_id, state} = open(state)

    {:reply_multi_world_encrypted, [_ack, {:server_ic_comm_directed_message, reply}], _} =
      FieldKitHandler.message(message_payload(channel_id, "{oops"), state)

    assert {_, %{"ok" => false, "re" => nil, "error" => %{"code" => "bad_request"}}, _} =
             read_directed(reply)
  end

  test "a message on a channel id that is not the player's is NotInChannel, and nothing runs", %{
    state: state
  } do
    {channel_id, state} = open(state)

    {:reply_world_encrypted, :server_ic_comm_message_result, payload, _} =
      FieldKitHandler.message(
        message_payload(channel_id + 1, ~s({"v":1,"id":1,"op":"hello"})),
        state
      )

    assert {_, _, result} = read_result(payload)
    assert result == ICComm.message_result(:not_in_channel)

    # Before any join, too.
    {:reply_world_encrypted, :server_ic_comm_message_result, _, _} =
      FieldKitHandler.message(message_payload(77, ~s({"v":1,"id":1,"op":"hello"})), %{
        state
        | session_data: Map.delete(state.session_data, :field_kit)
      })
  end

  test "a Field Kit channel from an earlier connection, with no join on this one, is taken up again",
       %{state: state, character: character} do
    # The client kept the channel it joined before a character switch and sends no new join.
    {channel_id, _old} = open(state)
    request = ~s({"v":1,"id":5,"op":"hello","args":{"version":"1.0.1"}})

    {:reply_multi_world_encrypted,
     [{:server_ic_comm_message_result, ack}, {:server_ic_comm_directed_message, reply}], state} =
      FieldKitHandler.message(message_payload(channel_id, request, 9), state)

    assert {^channel_id, 9, sent} = read_result(ack)
    assert sent == ICComm.message_result(:sent)
    assert {^channel_id, %{"re" => 5, "ok" => true}, _} = read_directed(reply)
    assert %{channel_id: ^channel_id} = state.session_data[:field_kit]
    assert FieldKit.connection(character.id) == self()
  end

  test "more than 30 requests in 10 seconds are throttled", %{state: state} do
    {channel_id, state} = open(state)
    request = ~s({"v":1,"id":3,"op":"bug.status"})

    state =
      Enum.reduce(1..30, state, fn _, state ->
        {:reply_multi_world_encrypted, [{:server_ic_comm_message_result, ack} | _], state} =
          FieldKitHandler.message(message_payload(channel_id, request), state)

        assert {_, _, 1} = read_result(ack)
        state
      end)

    {:reply_multi_world_encrypted, [{_, ack}, {_, reply}], _} =
      FieldKitHandler.message(message_payload(channel_id, request), state)

    assert {_, _, throttled} = read_result(ack)
    assert throttled == ICComm.message_result(:throttled)
    assert {_, %{"re" => 3, "error" => %{"code" => "throttled"}}, _} = read_directed(reply)
  end

  test "closing and reopening the channel does not start the throttle afresh", %{state: state} do
    # The review's proof: 29 requests, ClientICCommChannelNotJoined, again; the channel comes back
    # by a join (a new id) or by the next message (the old id, taken up again), and was never
    # throttled.
    request = ~s({"v":1,"id":3,"op":"hello"})

    {results, _} =
      Enum.reduce(1..4, {[], open(state)}, fn cycle, {results, {channel_id, state}} ->
        {results, state} =
          Enum.reduce(1..29, {results, state}, fn _, {results, state} ->
            {:reply_multi_world_encrypted, [{:server_ic_comm_message_result, ack} | _], state} =
              FieldKitHandler.message(message_payload(channel_id, request), state)

            {_, _, result} = read_result(ack)
            {[result | results], state}
          end)

        not_joined =
          PacketWriter.new()
          |> PacketWriter.write_bits(channel_id, 64)
          |> PacketWriter.to_binary()

        {:ok, state} = FieldKitHandler.not_joined(not_joined, state)
        refute Map.has_key?(state.session_data, :field_kit)

        # Odd cycles reopen with a join; even ones send the next message with no join.
        next = if rem(cycle, 2) == 1, do: open(state), else: {channel_id, state}
        {results, next}
      end)

    sent = ICComm.message_result(:sent)
    throttled = ICComm.message_result(:throttled)
    assert Enum.count(results, &(&1 == sent)) == 30
    assert Enum.count(results, &(&1 == throttled)) == 4 * 29 - 30
  end

  # The resends of the join reply arrive here as {:run, ...} (the test process is the connection).
  defp resends_within(ms, count \\ 0) do
    receive do
      {:run, _from, _ref, fun} when is_function(fun, 1) -> resends_within(ms, count + 1)
    after
      ms -> count
    end
  end

  test "joins again while the resends are pending schedule no more of them", %{state: state} do
    {channel_id, state} = open(state)

    state =
      Enum.reduce(1..4, state, fn _, state ->
        {:reply_world_encrypted, :server_ic_comm_channel_join, payload, state} =
          FieldKitHandler.join(join_payload(FieldKit.channel_name()), state)

        assert {_, ^channel_id, _} = read_join(payload)
        state
      end)

    # One set for the channel: the first resend (after 1 s) once, not once per join.
    assert resends_within(1_500) == 1
    assert {^channel_id, _until} = state.session_data.field_kit_limits.resends
  end

  test "more than 5 joins in 10 seconds are ignored", %{state: state} do
    # Each join after ClientICCommChannelNotJoined is a new channel, with its own resends.
    {replies, _state} =
      Enum.reduce(1..12, {0, state}, fn _, {replies, state} ->
        case FieldKitHandler.join(join_payload(FieldKit.channel_name()), state) do
          {:reply_world_encrypted, :server_ic_comm_channel_join, payload, state} ->
            {_, channel_id, _} = read_join(payload)

            closed =
              PacketWriter.new()
              |> PacketWriter.write_bits(channel_id, 64)
              |> PacketWriter.to_binary()

            {:ok, state} = FieldKitHandler.not_joined(closed, state)
            {replies + 1, state}

          {:ok, state} ->
            {replies, state}
        end
      end)

    assert replies == 5
    assert resends_within(1_500) == 5
  end

  test "ClientICCommChannelNotJoined for the player's channel closes it", %{state: state} do
    {channel_id, state} = open(state)

    payload =
      PacketWriter.new() |> PacketWriter.write_bits(channel_id, 64) |> PacketWriter.to_binary()

    {:ok, state} = FieldKitHandler.not_joined(payload, state)
    refute Map.has_key?(state.session_data, :field_kit)
  end

  test "a push reaches only the character whose addon has the channel open", %{
    state: state,
    character: character
  } do
    assert FieldKit.push(character.id, "bug.status", %{report_id: 1}) == :offline
    {channel_id, state} = open(state)

    message = BezgelorWorld.FieldKit.Protocol.push("bug.status", %{report_id: 1, status: "fixed"})

    assert {:sent, [{:server_ic_comm_directed_message, payload}], _} =
             FieldKit.deliver(state, character.id, message)

    assert {^channel_id, %{"push" => "bug.status", "data" => %{"status" => "fixed"}}, _} =
             read_directed(payload)

    # The connection now plays another character, or closed the channel: nothing is sent.
    assert {:not_open, [], _} = FieldKit.deliver(state, character.id + 1, message)
    closed = %{state | session_data: Map.delete(state.session_data, :field_kit)}
    assert {:not_open, [], _} = FieldKit.deliver(closed, character.id, message)
  end

  test "push hands the update to the registered connection", %{character: character} do
    me = self()

    # A stand-in connection: registers itself, then answers the {:run, ...} the push sends.
    conn =
      spawn_link(fn ->
        FieldKit.register(character.id)
        send(me, :registered)

        receive do
          {:run, from, ref, fun} ->
            state = %{session_data: %{character_id: character.id, field_kit: %{channel_id: 9}}}
            {result, packets, _} = fun.(state)
            send(from, {ref, result})
            send(me, {:delivered, result, packets})
        end
      end)

    assert_receive :registered
    assert FieldKit.connection(character.id) == conn
    assert :ok = FieldKit.push(character.id, "bug.status", %{report_id: 2})
    assert_receive {:delivered, :sent, [{:server_ic_comm_directed_message, _}]}, 2_000
  end
end
