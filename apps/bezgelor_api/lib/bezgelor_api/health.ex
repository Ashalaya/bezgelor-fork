defmodule BezgelorApi.Health do
  @moduledoc """
  The server's health report for `GET /health` (foundation F9).

  Checks:

  - **listeners**: the auth (`:sts_listener`), realm (`:realm_listener`) and
    world (`:world_listener`) Ranch listeners. A server that is switched
    off (`start_server: false`) is `"disabled"`, not down.
  - **database**: `SELECT 1` through `BezgelorDb.Repo`, 1.5 s timeout, with
    the round-trip time.
  - **zones**: running zone instances, players in them, the slowest tick p95
    and the worst tick lag (how long past its 250 ms schedule a zone is; a zone
    that stopped ticking shows as a large lag and is listed under `stalled`).
  - **write_behind**: saving player progress (`BezgelorDb.WriteBehind.Stats`):
    jobs queued now, the age of the oldest, the worst and p95 lag of the last
    5 minutes, retries and dropped writes since start. A lag over the
    threshold or a recent dropped write is an alert (`:write_behind_lag`,
    `:write_behind_dropped`), so the report is `"degraded"`.
  - **alerts**: the active alert rules (`BezgelorWorld.Telemetry.Alerts`).
  - **realm**: which server instance answers (`BezgelorCore.Realm`): id, name and instance label.
  - **build**: the build the server runs from (`BezgelorCore.Build.id/0`): the short git commit, or
    `"unknown"`, or the value of `BEZGELOR_BUILD`; a hot deploy sets it to the commit it loaded.

  Status: `"down"` when the database or an enabled listener is down (HTTP 503),
  `"degraded"` when an alert is active or a zone is stalled (HTTP 200), `"starting"` while the
  server is warming up (below), else `"ok"` (HTTP 200).

  **Warming up.** For the first `window_s` seconds after the start (default 90, the cap;
  `config :bezgelor_api, :health_warmup, window_s: ...`, 0 turns it off) the report is `"starting"`
  until every zone has ticked once, and carries `warmup: %{zones: n, warming: n, uptime_seconds: s,
  window_seconds: w}`. In that time the zone alerts (tick time, lateness, whole tick missed, queue)
  are listed under `warmup_alerts`, not `alerts`, so a restart does not read as a fault; a database
  or listener that is down, a stalled zone and every other alert show as ever. After the window,
  or once all zones have ticked, the normal rules apply: a zone that is still late then alerts.
  """

  alias BezgelorWorld.Telemetry.{Alerts, Store}

  @listeners [
    auth: {:bezgelor_auth, :sts_listener},
    realm: {:bezgelor_realm, :realm_listener},
    world: {:bezgelor_world, :world_listener}
  ]

  @tick_ms 250
  @db_timeout 1_500
  @window_s 90
  # The alert rules that a zone's first moments can raise.
  @warmup_rules [:zone_tick_p95, :zone_tick_lateness, :zone_tick_missed, :zone_queue]

  @type report :: %{status: String.t(), http_status: 200 | 503}

  defp realm do
    %{
      id: BezgelorCore.Realm.id(),
      name: BezgelorCore.Realm.display_name(),
      instance: BezgelorCore.Realm.label()
    }
  end

  @doc "Run the checks; the map is what `/health` returns as JSON (`http_status` is not part of the body)."
  @spec report() :: map()
  def report do
    listeners = listeners()
    database = database()
    zones = zones()
    write_behind = write_behind()
    uptime = div(elem(:erlang.statistics(:wall_clock), 0), 1000)
    warmup = warmup(zones, uptime)
    {warmup_alerts, alerts} = if warmup, do: split_warmup(alerts()), else: {[], alerts()}

    status = status(listeners, database, zones, alerts, warmup != nil)

    %{
      status: status,
      realm: realm(),
      build: BezgelorCore.Build.id(),
      uptime_seconds: uptime,
      listeners: listeners,
      database: database,
      zones: zones,
      write_behind: write_behind,
      alerts: alerts
    }
    |> Map.merge(if warmup, do: %{warmup: warmup, warmup_alerts: warmup_alerts}, else: %{})
    |> Map.merge(handoff())
  end

  @doc """
  The warm-up state (pure): `zones` is `zones/0`, `uptime` the seconds since the start. `nil` when
  the server is warm: past the window (`config :bezgelor_api, :health_warmup, window_s:`, default
  #{@window_s}), or every running zone has ticked once. Otherwise
  `%{zones: running, warming: not yet ticked, uptime_seconds: s, window_seconds: w}`; no running zone
  yet counts as warming.
  """
  @spec warmup(map(), non_neg_integer(), non_neg_integer() | nil) :: map() | nil
  def warmup(zones, uptime, window_s \\ nil) do
    window = window_s || Keyword.get(Application.get_env(:bezgelor_api, :health_warmup, []), :window_s, @window_s)
    warming = Map.get(zones, :warming, 0)

    if uptime < window and (zones.count == 0 or warming > 0) do
      %{
        zones: zones.count,
        warming: if(zones.count == 0, do: 1, else: warming),
        uptime_seconds: uptime,
        window_seconds: window
      }
    end
  end

  @doc "The zone alerts a warm-up can raise go apart (`{apart, kept}`); every other alert stays."
  @spec split_warmup([map()]) :: {[map()], [map()]}
  def split_warmup(alerts), do: Enum.split_with(alerts, &(&1.rule in @warmup_rules))

  @doc """
  The realm handoff (docs/design/test-world.md), only on a server that has it configured: on
  live `%{handoff: %{role: "live", realms: [2]}}`; on a test world the gate's state,
  `%{handoff: %{role: "test", status: "open" | "starting" | "incompatible" | "unavailable"}}`
  (the world port is closed unless "open").
  """
  @spec handoff() :: map()
  def handoff do
    cond do
      BezgelorProtocol.Handoff.client?() -> %{handoff: Map.put(gate_status(), :role, "test")}
      BezgelorProtocol.Handoff.serving?() -> %{handoff: %{role: "live", realms: BezgelorProtocol.Handoff.trusted_realms()}}
      true -> %{}
    end
  end

  defp gate_status do
    case BezgelorWorld.Handoff.Gate.status() do
      :open -> %{status: "open"}
      :starting -> %{status: "starting"}
      {:closed, {:unavailable, reason}} -> %{status: "unavailable", detail: inspect(reason, limit: 5)}
      {:closed, reason} -> %{status: "incompatible", detail: inspect(reason, limit: 5)}
    end
  catch
    :exit, _ -> %{status: "down"}
  end

  @doc "HTTP status for a report."
  @spec http_status(map()) :: 200 | 503
  def http_status(%{status: "down"}), do: 503
  def http_status(_report), do: 200

  @doc false
  def status(listeners, database, zones, alerts, warming? \\ false) do
    cond do
      database.status != "up" -> "down"
      Enum.any?(listeners, fn {_name, l} -> l.status == "down" end) -> "down"
      alerts != [] or zones.stalled != [] -> "degraded"
      warming? -> "starting"
      true -> "ok"
    end
  end

  @doc "The listeners: `%{auth: %{status: \"up\" | \"down\" | \"disabled\", port: integer | nil}, ...}`."
  @spec listeners() :: map()
  def listeners do
    Map.new(@listeners, fn {name, {app, ref}} ->
      {name, listener(app, ref)}
    end)
  end

  defp listener(app, ref) do
    if Application.get_env(app, :start_server, true) do
      try do
        case :ranch.get_status(ref) do
          :running -> %{status: "up", port: :ranch.get_port(ref)}
          other -> %{status: "down", port: nil, detail: inspect(other)}
        end
      catch
        _, _ -> %{status: "down", port: nil}
      end
    else
      %{status: "disabled", port: nil}
    end
  end

  @doc "Database reachability and round-trip time."
  @spec database() :: map()
  def database do
    started = System.monotonic_time(:millisecond)

    task = Task.async(db_query())

    case Task.yield(task, @db_timeout + 200) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, _}} ->
        %{status: "up", latency_ms: System.monotonic_time(:millisecond) - started}

      {:ok, {:error, error}} ->
        %{status: "down", error: error |> Exception.message() |> String.slice(0, 200)}

      {:exit, reason} ->
        %{status: "down", error: inspect(reason) |> String.slice(0, 200)}

      nil ->
        %{status: "down", error: "timeout"}
    end
  catch
    kind, reason -> %{status: "down", error: Exception.format_banner(kind, reason) |> String.slice(0, 200)}
  end

  # `config :bezgelor_api, :db_check, fun/0` replaces the query (tests simulate an outage).
  defp db_query do
    Application.get_env(:bezgelor_api, :db_check) ||
      fn -> BezgelorDb.Repo.query("SELECT 1", [], timeout: @db_timeout) end
  end

  @doc "Zone instances: count, players, slowest tick p95, worst tick lag and lateness p95, stalled instances."
  @spec zones() :: map()
  def zones do
    stats = Enum.filter(Store.zone_stats(), &Store.zone_running?/1)
    stalled_after = Keyword.fetch!(Alerts.settings(), :zone_stalled_ms)

    %{
      count: running_count(),
      players: stats |> Enum.map(& &1.players) |> Enum.sum(),
      tick_p95_ms: stats |> Enum.map(& &1.p95_ms) |> Enum.max(fn -> 0.0 end) |> Float.round(2),
      tick_lag_ms:
        stats
        |> Enum.map(&max(&1.age_ms - @tick_ms, 0))
        |> Enum.max(fn -> 0 end),
      lateness_p95_ms: stats |> Enum.map(& &1.lateness_p95_ms) |> Enum.max(fn -> 0.0 end) |> Float.round(2),
      # Running zones that have not ticked yet (the warm-up's count).
      warming: max(running_count() - Enum.count(stats, &(&1.ticks > 0)), 0),
      stalled:
        for(z <- stats, z.age_ms > stalled_after, do: "#{z.zone_id}/#{z.instance_id}")
    }
  end

  @doc "Saving player progress: the queue, the lag of the last 5 minutes, retries and dropped writes."
  @spec write_behind() :: map()
  def write_behind do
    s = BezgelorDb.WriteBehind.Stats.snapshot()

    %{
      queued: s.queued,
      oldest_ms: s.oldest_ms,
      lag_p95_ms: s.lag.p95_ms,
      lag_max_ms: s.lag.max_ms,
      retried: s.retried,
      dropped: s.dropped
    }
  catch
    _, _ -> %{}
  end

  defp running_count do
    BezgelorWorld.Zone.InstanceSupervisor.instance_count()
  catch
    _, _ -> 0
  end

  defp alerts do
    for a <- Alerts.active(), do: %{rule: a.rule, severity: a.severity, message: a.message}
  catch
    _, _ -> []
  end
end
