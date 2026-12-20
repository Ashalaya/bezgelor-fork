defmodule BezgelorProtocol.Handler.StatisticsConnectionHandlerTest do
  @moduledoc """
  Every ClientStatisticsConnection the client sends adds its round trip to the connection's
  histogram, in `session_data[:latency]` and in the live table `/c latency` reads (#2498).
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorProtocol.{Latency, PacketWriter}
  alias BezgelorProtocol.Handler.StatisticsConnectionHandler
  alias BezgelorProtocol.Latency.Table

  # average_rtt_ms, bytes received, bytes sent, and a count of 4 (the low bit is a flag).
  defp payload(rtt_ms) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(rtt_ms)
    |> PacketWriter.write_uint32(100)
    |> PacketWriter.write_uint32(200)
    |> PacketWriter.write_uint32(8)
    |> PacketWriter.to_binary()
  end

  defp state do
    %{
      connection_type: :world,
      session_data: %{
        account_id: 77,
        character_id: 1234,
        character_name: "Pinger",
        entity_guid: 0x2000_0001,
        client_ip: {192, 168, 4, 9}
      }
    }
  end

  test "samples accumulate in the session's histogram" do
    state = state()
    assert {:ok, state} = StatisticsConnectionHandler.handle(payload(40), state)

    assert %Latency{n: 1} = state.session_data.latency

    assert {:ok, state} = StatisticsConnectionHandler.handle(payload(60), state)
    assert {:ok, state} = StatisticsConnectionHandler.handle(payload(90), state)

    latency = state.session_data.latency
    assert latency.n == 3
    assert latency.max == 90
    assert Latency.summary(latency) == %{samples: 3, p50: 60, p95: 90, max: 90}
  end

  test "the live row holds who and the histogram, keyed by the connection" do
    {:ok, first} = StatisticsConnectionHandler.handle(payload(40), state())
    {:ok, _second} = StatisticsConnectionHandler.handle(payload(80), first)

    assert [row] = Table.lookup(self())
    assert row.character_id == 1234
    assert row.character_name == "Pinger"
    assert row.account_id == 77
    assert row.latency.n == 2
    assert row.latency.max == 80
  end

  test "a round trip of 0 is not measured and adds no row" do
    {:ok, state} = StatisticsConnectionHandler.handle(payload(0), state())

    assert state.session_data[:latency] == nil
    assert Table.lookup(self()) == []
  end

  test "a round trip at character select, with no character in the world, adds no row" do
    at_select = update_in(state().session_data, &Map.delete(&1, :entity_guid))
    {:ok, state} = StatisticsConnectionHandler.handle(payload(40), at_select)

    assert state.session_data[:latency] == nil
    assert Table.lookup(self()) == []
  end
end
