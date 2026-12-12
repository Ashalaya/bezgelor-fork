defmodule BezgelorWorld.Telemetry.DbPoolTest do
  @moduledoc """
  The database pool's wait (`queue_time` of Ecto's `[:bezgelor_db, :repo, :query]` event) and the
  query time: the store's ring and its p50/p95/max, the sample in the history and the alert rule.

  The tests feed the event by hand. The running server's own queries (the event stream's sink, the
  write-behind) add a few small samples of their own, so every distribution here is built so that a
  handful of extra tiny values cannot change the answer.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Telemetry.{Alerts, Store}

  @event [:bezgelor_db, :repo, :query]

  # Ecto reports its times in native units; `queue_ms: nil` is a query on a connection the caller
  # already held (inside a transaction), which waited for nothing.
  defp query(queue_ms, query_ms) do
    native = &System.convert_time_unit(&1, :microsecond, :native)

    :telemetry.execute(
      @event,
      %{
        queue_time: queue_ms && native.(round(queue_ms * 1_000)),
        query_time: native.(round(query_ms * 1_000)),
        total_time: native.(round(((queue_ms || 0) + query_ms) * 1_000))
      },
      %{source: "characters", repo: BezgelorDb.Repo}
    )
  end

  defp many(n, queue_ms, query_ms), do: for(_ <- 1..n, do: query(queue_ms, query_ms))

  setup do
    Store.reset()
    on_exit(fn -> Store.reset() end)
    :ok
  end

  describe "Store.db_stats/0" do
    test "has every field, as numbers, with nothing recorded" do
      Store.reset()
      stats = Store.db_stats()

      for key <-
            ~w(queue_p50_ms queue_p95_ms queue_max_ms waited_pct query_p50_ms query_p95_ms query_max_ms)a do
        assert is_float(stats[key]), "#{key} is #{inspect(stats[key])}"
      end

      # The running server's own queries may have added a few samples already.
      assert stats.queue_samples < 50
      assert stats.queue_p95_ms < 5.0
    end

    test "gives the p50, p95 and max of the pool wait and of the query time, in milliseconds" do
      # 190 queries that waited 40 ms and ran for 5 ms, 10 that waited 400 ms and ran for 90 ms.
      many(190, 40, 5)
      many(10, 400, 90)

      stats = Store.db_stats()
      assert stats.queue_samples >= 200
      assert_in_delta stats.queue_p50_ms, 40.0, 0.01
      assert_in_delta stats.queue_p95_ms, 40.0, 0.01
      assert_in_delta stats.queue_max_ms, 400.0, 0.01
      assert_in_delta stats.query_p50_ms, 5.0, 0.01
      assert stats.query_max_ms >= 90.0
    end

    test "a query that held its connection already adds no pool wait" do
      # If a missing wait counted as 0 ms, the median of these 500 would be 0.
      many(250, nil, 1)
      many(250, 90, 1)

      stats = Store.db_stats()
      assert_in_delta stats.queue_p50_ms, 90.0, 0.01
      assert stats.query_samples >= 500
    end

    test "waited_pct is the share of pool checkouts that waited more than a millisecond" do
      many(80, 0.1, 1)
      many(20, 2.5, 1)

      # The server's own queries add small, unwaited samples: the share can only fall a little.
      assert_in_delta Store.db_stats().waited_pct, 20.0, 2.0
    end

    test "keeps the last 4,096 samples of each" do
      many(5_000, 3, 2)

      stats = Store.db_stats()
      assert stats.queue_samples == 4_096
      assert stats.query_samples == 4_096
    end

    test "carries the pool size the repo is configured with" do
      assert Store.db_stats().pool_size == BezgelorDb.Repo.config()[:pool_size]
    end

    test "reset/0 forgets the samples" do
      many(300, 40, 5)
      Store.reset()
      assert Store.db_stats().queue_samples < 50
    end

    test "a sample in the history carries the statistics, so the pages can chart them" do
      many(300, 40, 5)

      assert %{db: %{queue_p95_ms: p95, query_p95_ms: _, queue_max_ms: _}} = Store.sample_now()
      assert_in_delta p95, 40.0, 0.01
      assert %{db: %{queue_p95_ms: ^p95}} = Store.latest()
    end

    test "a handler that is given odd measurements is not detached" do
      :telemetry.execute(@event, %{}, %{})
      :telemetry.execute(@event, %{queue_time: nil, query_time: nil}, %{})
      many(300, 40, 5)
      assert Store.db_stats().queue_samples >= 300
    end
  end

  describe "Alerts" do
    @settings [db_pool_wait_p95_ms: 50, db_pool_min_samples: 200]

    defp stats(overrides) do
      Map.merge(
        %{
          queue_samples: 1_000,
          queue_p50_ms: 1.0,
          queue_p95_ms: 4.0,
          queue_max_ms: 9.0,
          waited_pct: 3.0,
          query_samples: 1_000,
          query_p50_ms: 1.0,
          query_p95_ms: 5.0,
          query_max_ms: 30.0,
          pool_size: 10
        },
        Map.new(overrides)
      )
    end

    test "the rule has designed defaults" do
      s = Alerts.settings()
      assert s[:db_pool_wait_p95_ms] == 50
      assert s[:db_pool_min_samples] == 200
    end

    test "a healthy pool raises nothing" do
      assert Alerts.db_pool_alerts(stats([]), @settings) == []
    end

    test "a wait p95 over the threshold raises a warning that names the pool size" do
      assert [alert] =
               Alerts.db_pool_alerts(
                 stats(queue_p95_ms: 75.5, queue_max_ms: 310.0, waited_pct: 12.0),
                 @settings
               )

      assert %{
               id: :db_pool_wait,
               rule: :db_pool_wait,
               severity: :warning,
               value: 75.5,
               threshold: 50
             } = alert

      assert alert.message =~ "75.5 ms"
      assert alert.message =~ "exceeds 50 ms"
      assert alert.message =~ "310.0 ms"
      assert alert.message =~ "pool size 10"
    end

    test "at the threshold, or with too few samples, nothing is raised" do
      assert Alerts.db_pool_alerts(stats(queue_p95_ms: 50.0), @settings) == []

      assert Alerts.db_pool_alerts(stats(queue_p95_ms: 500.0, queue_samples: 199), @settings) ==
               []
    end

    test "an unknown pool size is left out of the message" do
      assert [alert] = Alerts.db_pool_alerts(stats(queue_p95_ms: 60.0, pool_size: nil), @settings)
      refute alert.message =~ "pool size"
    end

    test "check_now/0 raises it once the store holds slow waits, and clears it when they are gone" do
      many(400, 90, 5)

      log =
        ExUnit.CaptureLog.capture_log([level: :warning], fn ->
          assert Enum.any?(Alerts.check_now(), &(&1.rule == :db_pool_wait))
        end)

      assert log =~ "[Alert] database pool"
      assert Enum.any?(Alerts.active(), &(&1.rule == :db_pool_wait))

      Store.reset()
      refute Enum.any?(Alerts.check_now(), &(&1.rule == :db_pool_wait))
    end
  end
end
