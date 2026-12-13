defmodule BezgelorPortalWeb.EventStreamExportController do
  @moduledoc """
  Downloads from the event stream (F12):

  - `GET /admin/event-stream/export`: the explorer's filter as CSV, streamed
    (at most 100 000 rows). Needs an admin with TOTP and `stream.export`;
    each export is audited (`stream.export`, with the filter). IP hashes are
    included, raw IPs never.
  - `GET /activity/export.csv` and `/activity/export.json`: a logged-in
    player's own data (`Bezgelor.Events.PlayerView`): everything about their
    account's characters and nothing else, streamed, at most `max_rows` events
    and rollups and `per_hour` downloads an hour (`player_limits/0`).
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorDb.Authorization
  alias Bezgelor.Events.{PlayerView, Query}
  alias BezgelorPortal.{RateLimiter, TOTP}
  alias BezgelorPortalWeb.Admin.EventStreamLive

  def admin(conn, params) do
    account = conn.assigns[:current_account]

    cond do
      is_nil(account) ->
        conn |> put_flash(:error, "You must be logged in.") |> redirect(to: "/login")

      not (Authorization.has_permission?(account, "stream.export") and TOTP.enabled?(account)) ->
        conn |> put_status(403) |> text("You don't have the stream.export permission.")

      true ->
        case EventStreamLive.filters(params) do
          {:ok, filters} ->
            Authorization.log_action(account, "stream.export", nil, nil, Map.take(params, ~w(type category character account ip_hash from to)))
            send_csv(conn, filters)

          {:error, message} ->
            conn |> put_status(400) |> text(message)
        end
    end
  end

  defp send_csv(conn, filters) do
    name = "events-#{DateTime.utc_now() |> DateTime.to_unix()}.csv"

    conn =
      conn
      |> put_resp_content_type("text/csv")
      |> put_resp_header("content-disposition", ~s(attachment; filename="#{name}"))
      |> send_chunked(200)

    {:ok, conn} = chunk(conn, Query.csv_header())

    {:ok, conn} =
      Query.stream_rows(filters, fn stream ->
        stream
        |> Stream.chunk_every(500)
        |> Enum.reduce(conn, fn rows, conn ->
          {:ok, conn} = chunk(conn, Enum.map(rows, &Query.csv_row/1))
          conn
        end)
      end)

    conn
  end

  # The player's export: at most max_rows events (and as many combat rollups), and per_hour
  # downloads an hour per account (config :bezgelor_portal, :activity_export; designed-values.md).
  @player_defaults %{max_rows: 100_000, per_hour: 3}

  @doc "The player export's limits: `%{max_rows, per_hour}` (`config :bezgelor_portal, :activity_export`)."
  @spec player_limits() :: %{max_rows: pos_integer(), per_hour: pos_integer()}
  def player_limits do
    Map.merge(@player_defaults, Map.new(Application.get_env(:bezgelor_portal, :activity_export, [])))
  end

  def player(conn, %{"format" => format}) when format in ["csv", "json"] do
    limits = player_limits()

    with %{} = account <- conn.assigns[:current_account],
         :ok <- RateLimiter.check_activity_export(account.id, limits.per_hour) do
      name = "bezgelor-activity-#{Date.utc_today()}.#{format}"

      conn
      |> put_resp_header("content-disposition", ~s(attachment; filename="#{name}"))
      |> send_player(format, account.id, limits.max_rows)
    else
      nil ->
        conn |> put_flash(:error, "You must be logged in.") |> redirect(to: "/login")

      {:error, :rate_limited} ->
        conn
        |> put_status(429)
        |> text("Too many exports: at most #{limits.per_hour} an hour. Please try again later.")
    end
  end

  def player(conn, _params), do: conn |> put_status(404) |> text("Unknown format")

  # Sent in pieces as they are read, so the history is never held in memory at once.
  defp send_player(conn, "csv", account_id, max_rows) do
    conn = conn |> put_resp_content_type("text/csv") |> send_chunked(200)
    {:ok, conn} = chunk(conn, PlayerView.csv_header())

    {:ok, conn} =
      PlayerView.stream_events(account_id, max_rows, fn chunks ->
        Enum.reduce(chunks, conn, fn events, conn ->
          {:ok, conn} = chunk(conn, PlayerView.csv_rows(events))
          conn
        end)
      end)

    conn
  end

  defp send_player(conn, "json", account_id, max_rows) do
    conn = conn |> put_resp_content_type("application/json") |> send_chunked(200)

    {:ok, conn} =
      chunk(conn, [
        ~s({"account_characters":),
        Jason.encode_to_iodata!(PlayerView.account_characters(account_id)),
        ~s(,"generated_at":),
        Jason.encode_to_iodata!(DateTime.utc_now()),
        ~s(,"events":[)
      ])

    conn = json_items(conn, &PlayerView.stream_events(account_id, max_rows, &1))
    {:ok, conn} = chunk(conn, ~s(],"combat_rollups":[))
    conn = json_items(conn, &PlayerView.stream_rollups(account_id, max_rows, &1))
    {:ok, conn} = chunk(conn, "]}")
    conn
  end

  # The elements of a JSON array, comma separated, from a stream of lists.
  defp json_items(conn, stream_fun) do
    {:ok, {conn, _first?}} =
      stream_fun.(fn chunks ->
        Enum.reduce(chunks, {conn, true}, fn
          [], acc ->
            acc

          items, {conn, first?} ->
            body = items |> Enum.map(&Jason.encode_to_iodata!/1) |> Enum.intersperse(",")
            {:ok, conn} = chunk(conn, if(first?, do: body, else: [",", body]))
            {conn, false}
        end)
      end)

    conn
  end
end
