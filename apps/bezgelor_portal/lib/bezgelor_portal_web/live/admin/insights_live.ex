defmodule BezgelorPortalWeb.Admin.InsightsLive do
  @moduledoc """
  Dashboards from the event stream (F12, `stream.view`): population over
  time, quest funnels, economy sources and sinks, zone activity, per-minute
  combat and zone performance rollups, over the last day, week or month.
  The client messages still without a handler are ranked from `packet.unhandled`.
  History comes from `event_rollups` and `game_events`; the live tiles at
  the top still come from F9's in-memory ring (`BezgelorWorld.Telemetry.Store`).

  The *Database* section is live too, not tied to the range above: the wait for a
  connection of the Ecto pool (the website, auth and world share it) and the query
  time, p50/p95/max over the store's last 4,096 queries, and the p95 of each over
  the store's 30 minutes of samples. The alert is `Alerts.db_pool_alerts/2`.
  """
  use BezgelorPortalWeb, :live_view

  alias Bezgelor.Events.Query
  alias BezgelorPortalWeb.StreamCharts
  alias BezgelorProtocol.PacketEvents
  alias BezgelorWorld.Telemetry.{Alerts, Store}

  @windows %{"day" => {86_400, "hour"}, "week" => {7 * 86_400, "hour"}, "month" => {30 * 86_400, "day"}}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(30_000, self(), :refresh)
    {:ok, assign(socket, page_title: "Insights", window: "day"), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    window = if Map.has_key?(@windows, params["window"]), do: params["window"], else: "day"
    {:noreply, socket |> assign(window: window) |> load()}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("window", %{"window" => w}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/admin/insights?#{%{window: w}}")}

  defp load(socket) do
    {seconds, bucket} = Map.fetch!(@windows, socket.assigns.window)
    to = DateTime.utc_now()
    from = DateTime.add(to, -seconds, :second)
    label = fn at -> Calendar.strftime(at, if(bucket == "day", do: "%m-%d", else: "%m-%d %H:00")) end

    combat = Query.rollups(~w(combat.cast combat.damage_dealt combat.damage_taken combat.healing), "global", "", from, to, bucket)

    series = fn type, key ->
      for r <- combat, r.type == type, do: {label.(r.at), Map.fetch!(r, key)}
    end

    performance = Query.performance(from, to, bucket)

    # The worst value of a zone.population field per zone instance, top 15.
    worst = fn field ->
      performance
      |> Enum.filter(&(&1.field == field))
      |> Enum.group_by(& &1.zone)
      |> Enum.map(fn {zone, rows} -> {zone, rows |> Enum.map(&StreamCharts.num(&1.max)) |> Enum.max(fn -> 0 end)} end)
      |> Enum.sort_by(&(-elem(&1, 1)))
      |> Enum.take(15)
    end

    perf = worst.("tick_p95_ms")

    economy = Query.economy(from, to)

    assign(socket,
      live: live(),
      db: Store.db_stats(),
      db_limit: Alerts.settings()[:db_pool_wait_p95_ms],
      db_queue: db_points(:queue_p95_ms),
      db_query: db_points(:query_p95_ms),
      population: for(p <- Query.population(from, to, bucket), do: {label.(p.at), p.max}),
      casts: series.("combat.cast", :count),
      damage: series.("combat.damage_dealt", :sum),
      perf: perf,
      lateness: worst.("lateness_p95_ms"),
      funnel: Query.quest_funnel(from, to, 20),
      sources: for(e <- economy, e.direction == "source", do: {"#{e.reason} (#{e.currency_id})", e.total}),
      sinks: for(e <- economy, e.direction == "sink", do: {"#{e.reason} (#{e.currency_id})", e.total}),
      zones: Query.zone_activity(from, to, 20),
      unhandled: Query.unhandled_messages(from, to) |> PacketEvents.still_unhandled() |> Enum.take(25)
    )
  end

  # One point per stored sample (30 minutes, 5 s apart): the p95 of the last queries at that moment.
  # A sample from before the statistics existed has none.
  defp db_points(key) do
    for %{at: at, db: db} <- Store.history(), is_map(db) do
      {Calendar.strftime(DateTime.from_unix!(at, :millisecond), "%H:%M:%S"), Map.fetch!(db, key)}
    end
  end

  defp ms(nil), do: "-"
  defp ms(n), do: :erlang.float_to_binary(n * 1.0, decimals: 1)

  defp live do
    case Store.latest() do
      nil -> %{online: nil, zones: nil}
      s -> %{online: s.online, zones: length(s.zones)}
    end
  rescue
    _ -> %{online: nil, zones: nil}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div class="flex items-center justify-between flex-wrap gap-2">
        <div>
          <h1 class="text-2xl font-bold">Insights</h1>
          <p class="text-base-content/70">
            History from the event stream (UTC). Live numbers: <.link navigate={~p"/admin/metrics"} class="link">Metrics</.link>.
            Raw events: <.link navigate={~p"/admin/event-stream"} class="link">Event Stream</.link>.
          </p>
        </div>
        <form method="post" id="window-form" phx-change="window">
          <select name="window" class="select select-bordered select-sm">
            <option value="day" selected={@window == "day"}>Last 24 hours</option>
            <option value="week" selected={@window == "week"}>Last 7 days</option>
            <option value="month" selected={@window == "month"}>Last 30 days</option>
          </select>
        </form>
      </div>

      <div class="stats shadow" id="live-tiles">
        <div class="stat">
          <div class="stat-title">Online now</div>
          <div class="stat-value">{@live.online || "-"}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Zone instances</div>
          <div class="stat-value">{@live.zones || "-"}</div>
        </div>
      </div>

      <div class="card bg-base-100 shadow" id="db-pool">
        <div class="card-body p-4">
          <h3 class="font-semibold">Database: pool wait and query time</h3>
          <p class="text-sm text-base-content/70">
            Live, over the last {@db.queue_samples} queries that took a connection from the pool of
            <span id="db-pool-size">{@db.pool_size || "-"}</span>
            (the website, login and world share it). A query that waits for a connection is waiting
            for the pool, not for the database; the alert is a wait p95 over {@db_limit} ms.
            {ms(@db.waited_pct)}% of those queries waited more than 1 ms.
          </p>
          <table class="table table-xs w-auto">
            <thead>
              <tr><th></th><th>p50 (ms)</th><th>p95 (ms)</th><th>max (ms)</th></tr>
            </thead>
            <tbody>
              <tr>
                <th>Wait for a pool connection</th>
                <td id="db-queue-p50">{ms(@db.queue_p50_ms)}</td>
                <td id="db-queue-p95" class={@db.queue_p95_ms > @db_limit && "text-error font-semibold"}>{ms(@db.queue_p95_ms)}</td>
                <td id="db-queue-max">{ms(@db.queue_max_ms)}</td>
              </tr>
              <tr>
                <th>Query time</th>
                <td id="db-query-p50">{ms(@db.query_p50_ms)}</td>
                <td id="db-query-p95">{ms(@db.query_p95_ms)}</td>
                <td id="db-query-max">{ms(@db.query_max_ms)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div class="grid grid-cols-1 xl:grid-cols-2 gap-4">
        <StreamCharts.line
          id="db-queue-chart"
          title="Database pool wait p95 (ms), last 30 minutes (live)"
          points={@db_queue}
          unit=" ms"
        />
        <StreamCharts.line
          id="db-query-chart"
          title="Database query time p95 (ms), last 30 minutes (live)"
          points={@db_query}
          unit=" ms"
        />
      </div>

      <div class="grid grid-cols-1 xl:grid-cols-2 gap-4">
        <StreamCharts.line id="population" title="Players online (peak per period)" points={@population} />
        <StreamCharts.line id="casts" title="Spell casts" points={@casts} />
        <StreamCharts.line id="damage" title="Damage dealt by players" points={@damage} />
        <StreamCharts.bars id="performance" title="Worst zone tick p95 (ms) by zone instance" rows={@perf} unit=" ms" />
        <StreamCharts.bars
          id="lateness"
          title="Worst zone tick lateness p95 (ms) by zone instance"
          rows={@lateness}
          unit=" ms"
        />
        <StreamCharts.bars id="economy-sources" title="Currency sources" rows={@sources} />
        <StreamCharts.bars id="economy-sinks" title="Currency sinks" rows={@sinks} />
      </div>

      <div class="grid grid-cols-1 xl:grid-cols-2 gap-4">
        <div class="card bg-base-100 shadow">
          <div class="card-body p-4">
            <h3 class="font-semibold">Quest funnel</h3>
            <table id="quest-funnel" class="table table-xs">
              <thead>
                <tr><th>Quest</th><th>Accepted</th><th>Completed</th><th>Abandoned</th><th>Completion</th></tr>
              </thead>
              <tbody>
                <tr :if={@funnel == []}><td colspan="5" class="text-base-content/50">No quests in this range yet.</td></tr>
                <tr :for={q <- @funnel}>
                  <td>
                    <.link navigate={~p"/admin/event-stream?#{%{type: "quest.completed"}}"} class="link">{q.quest_id}</.link>
                  </td>
                  <td>{q.accepted}</td>
                  <td>{q.completed}</td>
                  <td>{q.abandoned}</td>
                  <td>{if q.accepted > 0, do: "#{round(q.completed * 100 / q.accepted)}%", else: "-"}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <div class="card bg-base-100 shadow">
          <div class="card-body p-4">
            <h3 class="font-semibold">Zone activity</h3>
            <table id="zone-activity" class="table table-xs">
              <thead>
                <tr><th>World</th><th>Events</th><th>Characters</th><th>Kills</th><th>Deaths</th><th>Quests</th></tr>
              </thead>
              <tbody>
                <tr :if={@zones == []}><td colspan="6" class="text-base-content/50">No activity in this range yet.</td></tr>
                <tr :for={z <- @zones}>
                  <td>{z.world_id}</td>
                  <td>{z.events}</td>
                  <td>{z.characters}</td>
                  <td>{z.kills}</td>
                  <td>{z.deaths}</td>
                  <td>{z.quests}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body p-4">
          <h3 class="font-semibold">Client messages without a handler</h3>
          <p class="text-sm text-base-content/70">
            Ranked by the connections that sent each one; a connection counts once, however often it repeats a message.
            Messages that have a handler now are left out.
          </p>
          <table id="unhandled-messages" class="table table-xs">
            <thead>
              <tr>
                <th>Message</th>
                <th>Opcode</th>
                <th>Server</th>
                <th>Connections</th>
                <th>Accounts</th>
                <th>Last seen</th>
              </tr>
            </thead>
            <tbody>
              <tr :if={@unhandled == []}>
                <td colspan="6" class="text-base-content/50">None in this range.</td>
              </tr>
              <tr :for={m <- @unhandled}>
                <td>
                  <.link
                    navigate={~p"/admin/event-stream?#{%{type: "packet.unhandled"}}"}
                    class="link"
                  >
                    {m.opcode}
                  </.link>
                </td>
                <td class="font-mono">{opcode_hex(m.id)}</td>
                <td>{m.server}</td>
                <td>{m.connections}</td>
                <td>{m.accounts}</td>
                <td>{Calendar.strftime(m.last_seen, "%Y-%m-%d %H:%M")}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  defp opcode_hex(nil), do: "-"
  defp opcode_hex(id), do: "0x" <> String.pad_leading(Integer.to_string(id, 16), 4, "0")
end
