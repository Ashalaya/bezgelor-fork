defmodule BezgelorWorld.Telemetry.Poller do
  @moduledoc """
  Periodic measurements (`:telemetry_poller`, every 10 s) that turn the
  metrics store's state into events LiveDashboard and any `Telemetry.Metrics`
  reporter can chart. They read the store's ETS tables and process info; they
  never call into a zone.

  Events:

  - `[:bezgelor, :zone, :population]` per zone instance: `players`,
    `creatures`, `queue_len`, `tick_p50_ms`, `tick_p95_ms`, `tick_max_ms`,
    `lateness_p95_ms`, `lateness_max_ms` (how late the ticks started: the
    tick message's wait in the zone's mailbox); metadata `zone_id`,
    `instance_id`.
  - `[:bezgelor, :zone, :by_zone]` per zone id (the metrics exporter's view,
    `docs/observability.md`): the zone's running instances summed or reduced,
    with metadata `zone_id` only. `players`, `creatures`, `instances` are sums;
    `queue_len`, `tick_p95_ms`, `tick_max_ms`, `lateness_p95_ms`,
    `lateness_max_ms` the maximum over the instances; `tick_samples`,
    `lateness_samples` the minimum (the weakest evidence); `tick_age_max_ms`
    the longest time since an instance last ticked. A zone with no running
    instance gets one last event with `instances: 0` and zeros, so a gauge does
    not keep its old numbers. Plain telemetry (not the event stream).
  - `[:bezgelor, :stream, :stats]`: `dropped`, `lost` (cumulative since start,
    from `Bezgelor.Events.stats/0`; `lost` is the sink's `failed` count).
  - `[:bezgelor, :write_behind, :stats]`: `queued`, `oldest_ms`, `lag_p95_ms`,
    `dropped` (`BezgelorDb.WriteBehind.Stats.snapshot/1`).
  - `[:bezgelor, :abuse, :detector]` per detector (metadata `detector`):
    `value` (the highest window count over all keys, never a key) and
    `threshold`.
  - `[:bezgelor, :world, :online]`: `players` (sessions), `zones`.
  - `[:bezgelor, :connection, :queues]`: `count`, `total`, `max` (mailbox
    lengths of the world connections, their send queues).
  - `[:bezgelor, :packet, :totals]`: `packets`, `bytes` sent since start.
  - `[:bezgelor, :vm, :system]`: `process_count`, `port_count`,
    `schedulers_online`, `ets_tables`, `atom_count`, `memory_mb`, `run_queue`.

  Each is emitted through the event stream (`Bezgelor.Events.emit/2`, tier 2:
  `zone.population`, `world.online`, `connection.queues`, `packet.totals`,
  `vm.system`), which fires the same telemetry event and keeps per-minute
  count, mean, min and max in `event_rollups` forever (F12 decision 2). The
  raw samples stay in `Telemetry.Store` for the live charts.
  """

  alias Bezgelor.Events

  alias BezgelorProtocol.PacketStats
  alias BezgelorWorld.Telemetry.Store
  alias BezgelorWorld.WorldManager

  @doc false
  def zones do
    stats = Store.zone_stats()

    for z <- stats do
      Events.emit(:zone_population, %{
        world_id: z.zone_id,
        instance_id: z.instance_id,
        players: z.players,
        creatures: z.creatures,
        queue_len: z.queue_len,
        tick_p50_ms: z.p50_ms,
        tick_p95_ms: z.p95_ms,
        tick_max_ms: z.max_ms,
        lateness_p95_ms: z.lateness_p95_ms,
        lateness_max_ms: z.lateness_max_ms
      })
    end

    Events.emit(:world_online, %{players: online(), zones: length(stats)})
    emit_by_zone(stats)
  end

  # The zone ids of the last by_zone emission, kept in the dictionary of the process that runs the
  # measurements (the telemetry_poller), the only one that reads or writes it. Not :persistent_term:
  # the set changes whenever a zone starts or stops, and every change of a persistent term makes
  # the runtime scan all processes. After a poller restart the set starts empty, so a zone that
  # stopped during the restart keeps its last numbers until it runs again.
  @by_zone_key {__MODULE__, :by_zone_ids}

  defp emit_by_zone(stats) do
    rows = stats |> Enum.filter(&Store.zone_running?/1) |> by_zone()
    ids = MapSet.new(rows, & &1.zone_id)
    known = Process.get(@by_zone_key, MapSet.new())

    Enum.each(rows, fn %{zone_id: zone_id} = row ->
      :telemetry.execute([:bezgelor, :zone, :by_zone], Map.delete(row, :zone_id), %{zone_id: zone_id})
    end)

    Enum.each(MapSet.difference(known, ids), fn zone_id ->
      :telemetry.execute([:bezgelor, :zone, :by_zone], empty_zone(), %{zone_id: zone_id})
    end)

    Process.put(@by_zone_key, ids)
    :ok
  rescue
    _ -> :ok
  end

  defp empty_zone do
    Map.new(
      ~w(players creatures instances queue_len tick_p95_ms tick_max_ms lateness_p95_ms lateness_max_ms
         tick_samples lateness_samples tick_age_max_ms)a,
      &{&1, 0}
    )
  end

  @doc """
  The per-zone aggregate of `Store.zone_stats/0` entries (already limited to the
  running instances): one map per zone id with the measurements of
  `[:bezgelor, :zone, :by_zone]`. The values are the ones `Telemetry.Alerts` and
  `BezgelorApi.Health` read per instance (`p95_ms`, `lateness_p95_ms`, `age_ms`).
  """
  @spec by_zone([map()]) :: [map()]
  def by_zone(stats) do
    stats
    |> Enum.group_by(& &1.zone_id)
    |> Enum.map(fn {zone_id, list} ->
      %{
        zone_id: zone_id,
        players: sum(list, :players),
        creatures: sum(list, :creatures),
        instances: length(list),
        queue_len: max_of(list, :queue_len),
        tick_p95_ms: max_of(list, :p95_ms),
        tick_max_ms: max_of(list, :max_ms),
        lateness_p95_ms: max_of(list, :lateness_p95_ms),
        lateness_max_ms: max_of(list, :lateness_max_ms),
        tick_samples: list |> Enum.map(& &1.samples) |> Enum.min(),
        lateness_samples: list |> Enum.map(&Map.get(&1, :lateness_samples, 0)) |> Enum.min(),
        tick_age_max_ms: max_of(list, :age_ms)
      }
    end)
    |> Enum.sort_by(& &1.zone_id)
  end

  defp sum(list, key), do: list |> Enum.map(&Map.get(&1, key, 0)) |> Enum.sum()
  defp max_of(list, key), do: list |> Enum.map(&Map.get(&1, key, 0)) |> Enum.max()

  @doc false
  def stream do
    stats = Events.stats()
    :telemetry.execute([:bezgelor, :stream, :stats], %{dropped: stats.dropped, lost: stats.failed}, %{})
  catch
    _, _ -> :ok
  end

  @doc false
  def write_behind do
    s = BezgelorDb.WriteBehind.Stats.snapshot()

    :telemetry.execute(
      [:bezgelor, :write_behind, :stats],
      %{queued: s.queued, oldest_ms: s.oldest_ms, lag_p95_ms: s.lag.p95_ms, dropped: s.dropped},
      %{}
    )
  catch
    _, _ -> :ok
  end

  @doc false
  def abuse do
    for {detector, value, threshold} <- BezgelorWorld.Telemetry.Abuse.levels() do
      :telemetry.execute([:bezgelor, :abuse, :detector], %{value: value, threshold: threshold}, %{detector: detector})
    end

    :ok
  catch
    _, _ -> :ok
  end

  @doc false
  def connections do
    case Store.latest() do
      %{connections: conn} -> Events.emit(:connection_queues, conn)
      _ -> :ok
    end
  end

  @doc false
  def packets do
    Events.emit(:packet_totals, PacketStats.totals())
  end

  @doc false
  def vm do
    Events.emit(:vm_system, %{
      process_count: :erlang.system_info(:process_count),
      port_count: :erlang.system_info(:port_count),
      schedulers_online: :erlang.system_info(:schedulers_online),
      ets_tables: :erlang.system_info(:ets_count),
      atom_count: :erlang.system_info(:atom_count),
      memory_mb: :erlang.memory(:total) / 1_048_576,
      run_queue: :erlang.statistics(:total_run_queue_lengths)
    })
  end

  defp online do
    WorldManager.session_count()
  catch
    _, _ -> 0
  end
end
