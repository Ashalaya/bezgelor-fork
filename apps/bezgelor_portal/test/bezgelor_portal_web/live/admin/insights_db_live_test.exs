defmodule BezgelorPortalWeb.Admin.InsightsDbLiveTest do
  @moduledoc """
  The database section of /admin/insights: the wait for a pool connection and the query time,
  from `BezgelorWorld.Telemetry.Store` (p50/p95/max over the last 4,096 queries, and a chart of
  the p95 over the history's 30 minutes).
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag no_client_data: :database

  @moduletag permissions: ["stream.view"]

  alias BezgelorWorld.Telemetry.Store

  defp query(queue_ms, query_ms) do
    native = &System.convert_time_unit(&1, :microsecond, :native)

    :telemetry.execute(
      [:bezgelor_db, :repo, :query],
      %{
        queue_time: native.(round(queue_ms * 1_000)),
        query_time: native.(round(query_ms * 1_000))
      },
      %{source: "characters", repo: BezgelorDb.Repo}
    )
  end

  setup do
    Store.reset()
    on_exit(fn -> Store.reset() end)
    :ok
  end

  test "shows the pool wait and the query time, and charts the wait", %{conn: conn} do
    for _ <- 1..190, do: query(40, 5)
    for _ <- 1..10, do: query(400, 90)
    Store.sample_now()

    {:ok, view, html} = live(conn, ~p"/admin/insights")

    assert html =~ "Database"
    assert has_element?(view, "#db-pool")
    assert has_element?(view, "#db-queue-p50", "40.0")
    assert has_element?(view, "#db-queue-p95", "40.0")
    assert has_element?(view, "#db-queue-max", "400.0")
    assert has_element?(view, "#db-query-p50", "5.0")
    assert has_element?(view, "#db-pool-size", "#{BezgelorDb.Repo.config()[:pool_size]}")
    assert has_element?(view, "#db-queue-chart svg")
    assert has_element?(view, "#db-queue-chart", "Database pool wait")
    assert has_element?(view, "#db-query-chart svg")
  end

  test "renders the section with nothing recorded", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/insights")

    assert html =~ "Insights"
    assert has_element?(view, "#db-pool")
    assert has_element?(view, "#db-queue-chart")
  end

  test "the figures follow the refresh", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/insights")
    for _ <- 1..300, do: query(70, 3)
    Store.sample_now()

    send(view.pid, :refresh)
    assert render(view) =~ "70.0"
    assert has_element?(view, "#db-queue-p95", "70.0")
  end
end
