defmodule BezgelorWorld.Telemetry.MetricsInputsTest do
  @moduledoc """
  The numbers the metrics exporter reads (docs/observability.md, "Prometheus endpoint"): the
  per-zone aggregate, the abuse detectors' levels and the alert gauges' keys.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Telemetry.{Abuse, Alerts, Poller}

  defp inst(zone_id, instance_id, overrides) do
    Map.merge(
      %{
        zone_id: zone_id,
        instance_id: instance_id,
        players: 0,
        creatures: 0,
        queue_len: 0,
        samples: 256,
        p95_ms: 1.0,
        max_ms: 2.0,
        age_ms: 100,
        lateness_samples: 256,
        lateness_p95_ms: 0.5,
        lateness_max_ms: 1.0
      },
      Map.new(overrides)
    )
  end

  describe "Poller.by_zone/1" do
    test "sums the counts and takes the worst of the rest, per zone id" do
      stats = [
        inst(51, 1,
          players: 3,
          creatures: 100,
          queue_len: 4,
          p95_ms: 10.0,
          max_ms: 30.0,
          age_ms: 120,
          samples: 256,
          lateness_samples: 200,
          lateness_p95_ms: 2.0,
          lateness_max_ms: 9.0
        ),
        inst(51, 2,
          players: 5,
          creatures: 40,
          queue_len: 90,
          p95_ms: 80.0,
          max_ms: 25.0,
          age_ms: 900,
          samples: 31,
          lateness_samples: 256,
          lateness_p95_ms: 60.0,
          lateness_max_ms: 7.0
        ),
        inst(51, 77,
          players: 1,
          creatures: 10,
          queue_len: 0,
          p95_ms: 1.0,
          max_ms: 3.0,
          age_ms: 50
        ),
        inst(3, 1, players: 2, creatures: 7)
      ]

      assert [
               %{zone_id: 3, instances: 1, players: 2, creatures: 7},
               %{zone_id: 51} = z
             ] = Poller.by_zone(stats)

      assert z.players == 9
      assert z.creatures == 150
      assert z.instances == 3
      assert z.queue_len == 90
      assert z.tick_p95_ms == 80.0
      assert z.tick_max_ms == 30.0
      assert z.lateness_p95_ms == 60.0
      assert z.lateness_max_ms == 9.0
      assert z.tick_samples == 31
      assert z.lateness_samples == 200
      assert z.tick_age_max_ms == 900
    end

    test "the numbers are the ones the alert rules read per instance" do
      stats = [
        inst(1, 1,
          p95_ms: 140.0,
          queue_len: 296,
          age_ms: 9_000,
          lateness_p95_ms: 80.0,
          lateness_max_ms: 310.0
        )
      ]

      [z] = Poller.by_zone(stats)

      rules =
        stats |> Alerts.evaluate([], Alerts.settings()) |> Enum.map(& &1.rule) |> Enum.sort()

      assert rules ==
               Enum.sort([
                 :zone_tick_p95,
                 :zone_tick_lateness,
                 :zone_tick_missed,
                 :zone_queue,
                 :zone_stalled
               ])

      assert z.tick_p95_ms > Alerts.settings()[:zone_tick_p95_ms]
      assert z.lateness_p95_ms > Alerts.settings()[:zone_tick_lateness_p95_ms]
      assert z.lateness_max_ms > Alerts.settings()[:zone_tick_lateness_max_ms]
      assert z.queue_len > Alerts.settings()[:zone_queue_len]
      assert z.tick_age_max_ms > Alerts.settings()[:zone_stalled_ms]
    end

    test "the poller emits one event per running zone id, with the zone id alone as metadata, and a last empty one when it is gone" do
      zone = 9_900_001
      ref = make_ref()
      me = self()

      :telemetry.attach(
        {__MODULE__, ref},
        [:bezgelor, :zone, :by_zone],
        fn _e, m, meta, _ -> if meta.zone_id == zone, do: send(me, {ref, m, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach({__MODULE__, ref}) end)

      # Two running instances of the zone; the tick events feed the store as in the game.
      for {instance, players} <- [{1, 3}, {2, 4}] do
        {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {zone, instance}, nil)

        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: System.convert_time_unit(2, :millisecond, :native)},
          %{
            zone_id: zone,
            instance_id: instance,
            players: players,
            creatures: 10,
            queue_len: instance,
            lateness_us: 500
          }
        )
      end

      Poller.zones()
      assert_receive {^ref, m, meta}
      assert meta == %{zone_id: zone}

      assert %{
               players: 7,
               creatures: 20,
               instances: 2,
               queue_len: 2,
               tick_samples: 1,
               lateness_samples: 1
             } = m

      assert m.tick_p95_ms > 0 and m.tick_age_max_ms >= 0

      Registry.unregister(BezgelorWorld.ZoneRegistry, {zone, 1})
      Registry.unregister(BezgelorWorld.ZoneRegistry, {zone, 2})
      Poller.zones()
      assert_receive {^ref, m, %{zone_id: ^zone}}
      assert %{instances: 0, players: 0, tick_age_max_ms: 0} = m

      # And then nothing more for it.
      Poller.zones()
      refute_receive {^ref, _, _}, 20
    end
  end

  describe "Abuse.levels/0" do
    setup do
      Abuse.reset()
      Application.put_env(:bezgelor_world, :abuse, chat_volume: {60, 1}, mail_volume: {30, 10})

      on_exit(fn ->
        Application.delete_env(:bezgelor_world, :abuse)
        Abuse.reset()
      end)
    end

    test "is the highest window count over the keys, with the threshold, and never a key" do
      for _ <- 1..5,
          do: Bezgelor.Events.emit(:chat_message, %{character_id: 1, channel: :say, length: 1})

      for _ <- 1..9,
          do: Bezgelor.Events.emit(:chat_message, %{character_id: 2, channel: :say, length: 1})

      levels = Abuse.levels()
      assert {:chat_volume, 9, 60} in levels
      assert {:mail_volume, 0, 30} in levels
      assert Enum.all?(levels, fn {d, v, t} -> is_atom(d) and is_number(v) and is_number(t) end)
    end
  end

  describe "Alerts.gauge_keys/1" do
    test "one {rule, zone_id} per rule and zone, never an instance or an abuse key" do
      alerts = [
        %{rule: :zone_queue, id: {:zone_queue, 51, 1}},
        %{rule: :zone_queue, id: {:zone_queue, 51, 9_001}},
        %{rule: :zone_stalled, id: {:zone_stalled, 3, 2}},
        %{rule: :abuse_chat_volume, id: {:abuse_chat_volume, 4242}},
        %{rule: :script_errors, id: :script_errors},
        %{rule: :write_behind_lag, id: :write_behind_lag}
      ]

      assert Alerts.gauge_keys(alerts) ==
               MapSet.new([
                 {:zone_queue, "51"},
                 {:zone_stalled, "3"},
                 {:abuse_chat_volume, ""},
                 {:script_errors, ""},
                 {:write_behind_lag, ""}
               ])
    end
  end
end
