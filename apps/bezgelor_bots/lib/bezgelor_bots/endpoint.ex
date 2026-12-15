defmodule BezgelorBots.Endpoint do
  @moduledoc """
  The listener of Bot Link: a WebSocket at `/botlink` (docs/design/bot-link.md), and nothing else.

  It listens on loopback. A program on another machine comes through the server's TLS proxy, which sets
  `x-forwarded-for`; such a connection is refused unless `link: [external: true]`.
  """

  @behaviour Plug

  import Plug.Conn

  alias BezgelorBots.{Config, Manager}

  @max_frame 1_000_000

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{path_info: ["botlink"], method: "GET"} = conn, _opts) do
    forwarded = conn |> get_req_header("x-forwarded-for") |> List.last()
    # The proxy appends the address it saw, so the last one is the one to trust.
    address =
      if forwarded,
        do: forwarded |> String.split(",") |> List.last() |> String.trim(),
        else: "local"

    cond do
      forwarded != nil and not Config.get(:link, :external) ->
        send_resp(conn, 403, "Bot Link is not open to other machines on this server.\n")

      Manager.blocked?(address) ->
        send_resp(conn, 429, "Too many wrong tokens. Try again in a minute.\n")

      get_req_header(conn, "upgrade") == [] ->
        send_resp(conn, 426, "This is a WebSocket. See docs/design/bot-link.md.\n")

      true ->
        conn
        |> WebSockAdapter.upgrade(BezgelorBots.Session, %{address: address},
          # The session has its own heartbeat.
          timeout: :infinity,
          compress: false,
          max_frame_size: @max_frame
        )
        |> halt()
    end
  end

  def call(conn, _opts), do: send_resp(conn, 404, "Not found\n")
end
