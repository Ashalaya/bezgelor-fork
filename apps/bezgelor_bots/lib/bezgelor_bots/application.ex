defmodule BezgelorBots.Application do
  @moduledoc """
  The server's half of player bots (docs/plans/2026-12-14-player-bots-spec.md): it starts nothing unless
  `config :bezgelor_bots, enabled: true`.
  """

  use Application

  require Logger

  alias BezgelorBots.Config

  @impl true
  def start(_type, _args) do
    children = if Config.enabled?(), do: core() ++ endpoint(), else: []
    Supervisor.start_link(children, strategy: :rest_for_one, name: BezgelorBots.Supervisor)
  end

  @doc false
  # All but the listener: the tests start these and a listener on a free port.
  def core do
    [
      # Bodies by character id
      {Registry, keys: :unique, name: BezgelorBots.Bodies},
      # Sessions by {:token, id} and {:owner, account id}
      {Registry, keys: :duplicate, name: BezgelorBots.Sessions},
      {Task.Supervisor, name: BezgelorBots.Tasks},
      BezgelorBots.Answers,
      # A body that stops is a bot that left: never started again by itself.
      {DynamicSupervisor, name: BezgelorBots.BodySupervisor, strategy: :one_for_one},
      BezgelorBots.Manager,
      BezgelorBots.Meter
    ]
  end

  defp endpoint do
    port = Config.get(:link, :port)
    Logger.info("Starting Bot Link on 127.0.0.1:#{port}")
    [listener(port)]
  end

  @doc false
  # Loopback only, whatever the settings: programs elsewhere come through the TLS proxy.
  def listener(port, opts \\ []) do
    {Bandit,
     [
       plug: BezgelorBots.Endpoint,
       ip: {127, 0, 0, 1},
       port: port,
       startup_log: false,
       thousand_island_options: [
         # A program that does not read blocks its session's send: after ten seconds the socket closes
         # (BezgelorBots.Session, "A program that reads too slowly").
         transport_options: [send_timeout: 10_000, send_timeout_close: true, nodelay: true]
       ]
     ] ++ opts}
  end
end
