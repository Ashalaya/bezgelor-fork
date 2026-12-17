defmodule BezgelorProtocol.Handler.StatisticsConnectionHandler do
  @moduledoc """
  Handler for ClientStatisticsConnection packets: the client's periodic report of its network
  health.

  Besides the `[:bezgelor, :client, :connection]` telemetry event, the reported round trip
  joins the connection's latency histogram (`BezgelorProtocol.Latency`), kept in
  `session_data[:latency]` and, live, in `BezgelorProtocol.Latency.Table` for `/c latency`.
  Nothing is written to the database per sample: the histogram becomes one row when the
  character leaves the world (`BezgelorProtocol.Latency.Flush`).
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.Latency
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientStatisticsConnection

  require Logger

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)
    character_name = state.session_data[:character_name] || "unknown"

    case ClientStatisticsConnection.read(reader) do
      {:ok, packet, _reader} ->
        measurements = %{
          rtt_ms: packet.average_rtt_ms,
          bytes_received_per_sec: packet.bytes_received_per_sec,
          bytes_sent_per_sec: packet.bytes_sent_per_sec,
          entity_count: packet.unit_hash_table_count
        }

        metadata = %{
          character_id: state.session_data[:character_id],
          character_name: character_name,
          account_id: state.session_data[:account_id]
        }

        :telemetry.execute([:bezgelor, :client, :connection], measurements, metadata)

        Logger.debug(
          "[Telemetry] #{character_name} - RTT: #{packet.average_rtt_ms}ms, " <>
            "recv: #{packet.bytes_received_per_sec} B/s, sent: #{packet.bytes_sent_per_sec} B/s"
        )

        {:ok, record_round_trip(state, packet.average_rtt_ms)}

      {:error, reason} ->
        Logger.warning("[Telemetry] Failed to parse connection stats: #{inspect(reason)}")
        {:ok, state}
    end
  end

  # The histogram in the session (what the flush stores) and the live row `/c latency` reads.
  # A round trip the histogram ignores (0, over a minute) leaves both as they were, and so does
  # one sent with no character in the world (at character select): no flush would clear it.
  defp record_round_trip(%{session_data: %{entity_guid: guid}} = state, rtt_ms)
       when guid != nil do
    previous = state.session_data[:latency]
    latency = Latency.add(previous || Latency.new(), rtt_ms)

    if latency.n > recorded(previous), do: store(latency, state), else: state
  end

  defp record_round_trip(state, _rtt_ms), do: state

  defp recorded(nil), do: 0
  defp recorded(%Latency{n: n}), do: n

  defp store(latency, state) do
    put_live_row(latency, state)
    put_in(state.session_data[:latency], latency)
  end

  defp put_live_row(latency, state) do
    session = state.session_data

    Latency.Table.put(self(), %{
      account_id: session[:account_id],
      character_id: session[:character_id],
      character_name: session[:character_name],
      latency: latency
    })
  end
end
