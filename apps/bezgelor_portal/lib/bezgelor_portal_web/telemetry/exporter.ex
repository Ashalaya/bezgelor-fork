defmodule BezgelorPortalWeb.Telemetry.Exporter do
  @moduledoc """
  The Prometheus endpoint of the game server: a `Peep` reporter holding the
  exported metrics (`BezgelorPortalWeb.Telemetry.Export`) and a Bandit listener
  on loopback that serves them at `GET /metrics`.

  It runs only when `METRICS_PORT` is set (`config :bezgelor_portal,
  :metrics_port`); `BezgelorPortalWeb.Telemetry` starts it then. The listener
  binds `127.0.0.1` and nothing else: a local agent scrapes it and sends the
  samples on. Options (for tests): `:port` (0 picks a free one, read it back with
  `port/1`), `:name` (the Peep worker, default `#{inspect(__MODULE__)}.Peep`) and
  `:metrics` (default `Export.metrics/0`).
  """

  use Supervisor

  alias BezgelorPortalWeb.Telemetry.Export

  @peep __MODULE__.Peep
  @listener __MODULE__.Listener

  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: Keyword.get(opts, :supervisor, __MODULE__))
  end

  @impl true
  def init(opts) do
    peep = Keyword.get(opts, :name, @peep)
    port = Keyword.fetch!(opts, :port)

    children = [
      {Peep, name: peep, metrics: Keyword.get_lazy(opts, :metrics, &Export.metrics/0)},
      Supervisor.child_spec(
        {Bandit,
         plug: {Peep.Plug, peep_worker: peep, on_unmatched_path: :halt},
         scheme: :http,
         ip: {127, 0, 0, 1},
         port: port,
         startup_log: false,
         thousand_island_options: [num_acceptors: 1]},
        id: {@listener, peep}
      )
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc "The address and port the listener is bound to (the real port when started with port 0)."
  @spec address(Supervisor.supervisor()) :: {:inet.ip_address(), :inet.port_number()}
  def address(supervisor \\ __MODULE__) do
    pid =
      supervisor
      |> Supervisor.which_children()
      |> Enum.find_value(fn {_id, pid, _type, modules} -> if modules == [Bandit], do: pid end)

    {:ok, address} = ThousandIsland.listener_info(pid)
    address
  end

  @doc "The port the listener is bound to."
  @spec port(Supervisor.supervisor()) :: :inet.port_number()
  def port(supervisor \\ __MODULE__), do: supervisor |> address() |> elem(1)
end
