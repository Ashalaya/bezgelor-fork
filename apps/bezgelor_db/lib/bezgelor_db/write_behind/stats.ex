defmodule BezgelorDb.WriteBehind.Stats do
  @moduledoc """
  What the admin pages and the health check show of `BezgelorDb.WriteBehind`,
  kept from its telemetry events (`[:bezgelor_db, :write_behind, :written |
  :retried | :dropped]`) in ETS tables this process owns. The handlers run in
  the writer that emits the event and only write to the tables.

    * counters since the node started: jobs written, retries, dropped jobs, and the
      session cache's reads (`session`: `hits` served from memory, `misses` read
      from the database, `stale` fills and puts that were refused because a write
      came between);
    * the lag of the last 4096 written jobs (from queued to committed), with
      the time each was written, for the worst and p95 lag over a window
      (default the last 5 minutes);
    * the last 10 dropped jobs (character, what, reason, when).

  The queue itself (depth, oldest job) is read from
  `BezgelorDb.WriteBehind.Tables` when asked. `snapshot/1` puts it all
  together; readers never call this process.
  """

  use GenServer

  alias BezgelorDb.WriteBehind.Tables

  @counters :bezgelor_write_behind_counters
  @lags :bezgelor_write_behind_lags
  @drops :bezgelor_write_behind_drops

  @ring_size 4096
  @drops_kept 10
  @handler_id "bezgelor-write-behind-stats"
  @events [
    [:bezgelor_db, :write_behind, :written],
    [:bezgelor_db, :write_behind, :retried],
    [:bezgelor_db, :write_behind, :dropped],
    [:bezgelor_db, :write_behind, :session]
  ]

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  The queue and the counters now:

    * `queued` (jobs), `characters` (with jobs queued), `oldest_ms` (age of the
      oldest queued job, 0 when none) and `top` (the `top` longest queues:
      `%{character_id, jobs, oldest_ms}`);
    * `lag`: `%{samples, max_ms, p95_ms}` of the jobs written in the last
      `window_ms`;
    * `written`, `retried`, `dropped` since the node started, and
      `recent_drops` (newest first: `%{at, character_id, what, tag, reason}`,
      `at` a `DateTime`).

  Options: `top` (default 5), `window_ms` (default 300_000).
  """
  @spec snapshot(keyword()) :: map()
  def snapshot(opts \\ []) do
    now = System.monotonic_time(:millisecond)
    window = Keyword.get(opts, :window_ms, 300_000)
    queues = Tables.queues()
    lags = lags_since(now - window)
    {p95, max} = percentiles(lags)

    %{
      queued: queues |> Enum.map(&elem(&1, 1)) |> Enum.sum(),
      characters: length(queues),
      oldest_ms: queues |> Enum.map(fn {_, _, at} -> now - at end) |> Enum.max(fn -> 0 end),
      top:
        for(
          {cid, n, at} <- Enum.take(queues, Keyword.get(opts, :top, 5)),
          do: %{character_id: cid, jobs: n, oldest_ms: now - at}
        ),
      lag: %{samples: length(lags), max_ms: max, p95_ms: p95},
      written: counter(:written),
      retried: counter(:retried),
      dropped: counter(:dropped),
      session: %{
        hits: counter(:session_hit),
        misses: counter(:session_miss),
        stale: counter(:session_stale)
      },
      recent_drops: recent_drops()
    }
  end

  @doc "Forget the counters, lags and drops (tests)."
  @spec reset() :: :ok
  def reset do
    Enum.each([@counters, @lags, @drops], &:ets.delete_all_objects/1)
    :ok
  rescue
    ArgumentError -> :ok
  end

  # -- telemetry handlers (in the writer) -------------------------------------------------

  @doc false
  def handle_event([_, _, :written], %{lag_ms: lag}, _meta, _config) do
    n = :ets.update_counter(@counters, :written, 1, {:written, 0})
    :ets.insert(@lags, {rem(n - 1, @ring_size), System.monotonic_time(:millisecond), lag})
    :ok
  rescue
    ArgumentError -> :ok
  end

  def handle_event([_, _, :retried], _measurements, _meta, _config), do: bump(:retried)

  def handle_event([_, _, :dropped], _measurements, meta, _config) do
    n = :ets.update_counter(@counters, :dropped, 1, {:dropped, 0})

    drop = %{
      at: DateTime.utc_now(),
      character_id: meta[:character_id],
      what: meta[:what],
      tag: meta[:tag],
      reason: inspect(meta[:reason], limit: 8, printable_limit: 200)
    }

    :ets.insert(@drops, {n, drop})
    :ets.select_delete(@drops, [{{:"$1", :_}, [{:"=<", :"$1", n - @drops_kept}], [true]}])
    :ok
  rescue
    ArgumentError -> :ok
  end

  def handle_event([_, _, :session], _measurements, %{result: result}, _config)
      when result in [:hit, :miss, :stale],
      do: bump(:"session_#{result}")

  def handle_event(_event, _measurements, _meta, _config), do: :ok

  defp bump(name) do
    :ets.update_counter(@counters, name, 1, {name, 0})
    :ok
  rescue
    ArgumentError -> :ok
  end

  # -- reading ----------------------------------------------------------------------------

  defp counter(name) do
    case :ets.lookup(@counters, name) do
      [{_, n}] -> n
      [] -> 0
    end
  rescue
    ArgumentError -> 0
  end

  defp lags_since(since) do
    :ets.select(@lags, [{{:_, :"$1", :"$2"}, [{:>=, :"$1", since}], [:"$2"]}])
  rescue
    ArgumentError -> []
  end

  defp recent_drops do
    @drops |> :ets.tab2list() |> Enum.sort_by(&elem(&1, 0), :desc) |> Enum.map(&elem(&1, 1))
  rescue
    ArgumentError -> []
  end

  @doc false
  # `{p95, max}` by nearest rank, `{0, 0}` for none.
  def percentiles([]), do: {0, 0}

  def percentiles(values) do
    sorted = Enum.sort(values)
    n = length(sorted)
    {Enum.at(sorted, max(ceil(0.95 * n) - 1, 0)), List.last(sorted)}
  end

  # -- GenServer --------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    Process.flag(:trap_exit, true)

    for table <- [@counters, @lags, @drops] do
      :ets.new(table, [
        :set,
        :public,
        :named_table,
        read_concurrency: true,
        write_concurrency: true
      ])
    end

    :telemetry.attach_many(@handler_id, @events, &__MODULE__.handle_event/4, nil)
    {:ok, nil}
  end

  @impl true
  def terminate(_reason, _state) do
    :telemetry.detach(@handler_id)
    :ok
  end
end
