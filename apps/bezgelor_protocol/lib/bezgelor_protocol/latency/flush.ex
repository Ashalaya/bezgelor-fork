defmodule BezgelorProtocol.Latency.Flush do
  @moduledoc """
  What a connection's round trips become when the character leaves the world (#2498): one
  `[Latency]` log line and one `connection_latency` row, then the session's histogram is
  cleared so the next character on the same connection starts fresh.

  Runs from `BezgelorProtocol.Connection.leave_world/2` (logout to character select and
  disconnect) and from `terminate/2`, so the last samples of a connection that drops are kept
  too. A write that fails is logged and never raised: a logout must go through whatever the
  database does. A connection that never reported a round trip writes nothing.
  """

  require Logger

  alias BezgelorDb.ConnectionLatency
  alias BezgelorProtocol.Latency
  alias BezgelorProtocol.Latency.Table

  @doc """
  Store the session's samples, if it has any, and clear them. Returns the session without
  `:latency`. The connection's live row (`Latency.Table`) goes too: it is flushed.
  """
  @spec flush(map()) :: map()
  def flush(session) when is_map(session) do
    case Latency.summary(session[:latency]) do
      nil ->
        delete_row()

      summary ->
        Logger.info(
          "[Latency] character #{session[:character_id]}: #{summary.samples} samples, " <>
            "p50 #{summary.p50} ms, p95 #{summary.p95} ms, max #{summary.max} ms"
        )

        record(session, summary)
        delete_row()
    end

    Map.delete(session, :latency)
  end

  defp record(session, summary) do
    ConnectionLatency.record(%{
      account_id: session[:account_id],
      character_id: session[:character_id],
      started_at: session[:latency].started_at,
      ended_at: DateTime.utc_now(),
      samples: summary.samples,
      p50: summary.p50,
      p95: summary.p95,
      max: summary.max,
      ip_prefix: Latency.ip_prefix(session[:client_ip])
    })
    |> case do
      {:ok, _row} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "[Latency] storing character #{session[:character_id]}'s round trips failed: #{inspect(reason)}"
        )

        :ok
    end
  rescue
    # The database being down (or the connection being torn down) must not stop a logout.
    error ->
      Logger.error(
        "[Latency] storing character #{session[:character_id]}'s round trips failed: #{Exception.message(error)}"
      )

      :ok
  end

  defp delete_row, do: Table.delete(self())
end
