defmodule BezgelorWorld.Zone.SlowTickTest do
  @moduledoc """
  A running zone logs a slow tick with the time of each of its parts (`Zone.TickPhases`), and the parts
  add up to the tick the `[:bezgelor, :zone, :tick]` span measured: production zone 51/1's tick p95 rose
  from about 10 ms to 35 to 50 ms for minutes at a time with the same players and creatures.
  """
  # Not async: the threshold is in the application environment.
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import ExUnit.CaptureLog

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, TickPhases}

  setup do
    for key <- [:zone_slow_tick_ms, :zone_slow_tick_log_every_ms] do
      before = Application.get_env(:bezgelor_world, key, :unset)

      on_exit(fn ->
        if before == :unset,
          do: Application.delete_env(:bezgelor_world, key),
          else: Application.put_env(:bezgelor_world, key, before)
      end)
    end

    :ok
  end

  defp start_zone(threshold_ms) do
    Application.put_env(:bezgelor_world, :zone_slow_tick_ms, threshold_ms)
    zone_id = System.unique_integer([:positive])

    {:ok, _pid} =
      InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Slow Tick Zone"})

    on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)

    entity = %Entity{guid: 4343, type: :player, name: "Nameless Probe", position: {0.0, 0.0, 0.0}}
    :ok = Instance.add_entity({zone_id, 1}, entity)
    zone_id
  end

  # Both events as one stream, in the order the zone sends them: `{:ev, :slow, m, meta}` for a slow tick,
  # `{:ev, :stop, us}` for every tick's span stop (a tick the empty zone rests through has a stop but no
  # slow tick).
  defp attach(zone_id) do
    me = self()
    id = "slow-tick-test-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      id,
      [[:bezgelor, :zone, :slow_tick], [:bezgelor, :zone, :tick, :stop]],
      fn
        [:bezgelor, :zone, :slow_tick], m, %{zone_id: ^zone_id} = meta, _ ->
          send(me, {:ev, :slow, m, meta})

        [:bezgelor, :zone, :tick, :stop], %{duration: d}, %{zone_id: ^zone_id}, _ ->
          send(me, {:ev, :stop, System.convert_time_unit(d, :native, :microsecond)})

        _event, _m, _meta, _ ->
          :ok
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # The next slow tick and its own span's duration (µs): the stream is read in order, so the stops of
  # the resting ticks before it are passed over and the first stop after it is its tick's.
  defp next_slow_tick do
    receive do
      {:ev, :slow, m, _meta} ->
        receive do
          {:ev, :stop, span_us} -> {m, span_us}
        after
          1_000 -> flunk("no span stop after a slow tick")
        end

      {:ev, :stop, _resting} ->
        next_slow_tick()
    after
      5_000 -> flunk("no slow tick in 5 s")
    end
  end

  test "a slow tick is logged with each part's time and the zone's players and creatures" do
    # 0 ms: every tick that runs is slow.
    zone_id = start_zone(0)
    attach(zone_id)

    log =
      capture_log(fn ->
        assert_receive {:ev, :slow, m, %{instance_id: 1, players: players, creatures: creatures}},
                       5_000

        assert is_integer(players) and is_integer(creatures)
        assert m.duration_us >= 0
      end)

    parts = Enum.map_join(TickPhases.phases(), ", ", &"#{&1} \\d+\\.\\d")

    assert log =~
             ~r/\[ZoneSlow\] zone #{zone_id}\/1: tick took \d+\.\d ms \(#{parts}, other \d+\.\d; players \d+, creatures \d+; since the last tick: view_diff /

    refute log =~ "Nameless Probe"
  end

  test "the parts add up to the whole tick the span measured" do
    zone_id = start_zone(0)
    attach(zone_id)

    capture_log(fn ->
      gaps_us =
        for _ <- 1..3 do
          # The slow-tick event comes inside the span, before its stop event.
          {m, span_us} = next_slow_tick()

          named = Enum.map(TickPhases.phases(), &Map.fetch!(m, :"#{&1}_us"))
          assert Enum.all?(named, &(&1 >= 0))
          assert m.other_us >= 0
          assert Enum.sum(named) + m.other_us == m.duration_us

          abs(m.duration_us - span_us)
        end

      # The total starts a clock read before the span and ends before the span's own stop metadata
      # and the log line. A busy machine can pause the zone between two of those clock reads, so the
      # closest tick counts: a total that measures something else is off in every tick.
      assert Enum.min(gaps_us) <= 5_000, "total and span differ by #{inspect(gaps_us)} us"
    end)
  end

  test "a fast tick logs nothing" do
    zone_id = start_zone(10_000)
    attach(zone_id)

    log =
      capture_log(fn ->
        # Five ticks, an idle one among them (an idle tick always runs; others may rest in an empty zone).
        for _ <- 1..5, do: assert_receive({:ev, :stop, _}, 2_000)
        refute_received {:ev, :slow, _, _}
      end)

    refute log =~ "tick took"
  end

  test "the threshold is read again on a running zone" do
    zone_id = start_zone(nil)
    attach(zone_id)

    capture_log(fn ->
      for _ <- 1..5, do: assert_receive({:ev, :stop, _}, 2_000)
      refute_received {:ev, :slow, _, _}

      Application.put_env(:bezgelor_world, :zone_slow_tick_ms, 0)
      assert_receive {:ev, :slow, _, _}, 5_000
    end)
  end

  test "a zone logs one slow tick a window, sends every one, and the next line counts the rest" do
    # Every tick slow; at most one line a second.
    Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, 1_000)
    zone_id = start_zone(0)
    attach(zone_id)
    line = ~r/\[ZoneSlow\] zone #{zone_id}\/1: tick took .*$/m

    log =
      capture_log(fn ->
        # Four slow ticks (about a second): an event for each, one line.
        for _ <- 1..4, do: assert_receive({:ev, :slow, _, _}, 5_000)
      end)

    assert [[first]] = Regex.scan(line, log)
    refute first =~ "more slow ticks"

    log =
      capture_log(fn ->
        # Past the second, short of the next: this line counts the slow ticks that got none.
        for _ <- 1..3, do: assert_receive({:ev, :slow, _, _}, 5_000)
      end)

    assert [[second]] = Regex.scan(line, log)

    assert [_, n] =
             Regex.run(~r/\(\+(\d+) more slow ticks since the last line\)(?: \|.*)?$/, second)

    assert String.to_integer(n) >= 2
  end

  test "when the slow ticks stop before the next line, the zone logs their count on its own" do
    Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, 1_000)
    zone_id = start_zone(0)
    attach(zone_id)

    log =
      capture_log(fn ->
        # A line, then slow ticks that get none.
        for _ <- 1..3, do: assert_receive({:ev, :slow, _, _}, 5_000)
        # The stretch ends: no tick is slow from the next idle tick on.
        Application.put_env(:bezgelor_world, :zone_slow_tick_ms, 10_000)
        # The settings are read within a second; the count a second after the last slow tick.
        Process.sleep(3_000)
      end)

    assert log =~
             ~r/\[ZoneSlow\] zone #{zone_id}\/1: \d+ more slow ticks? since the last line; none for \d+\.\d s since(?: \|.*)?$/m
  end

  test "a slow tick counts the creature view diffs the zone answered since the tick before" do
    zone_id = start_zone(0)
    attach(zone_id)

    capture_log(fn ->
      assert_receive {:ev, :slow, _, _}, 5_000

      {_entering, _leaving} =
        Instance.view_diff(
          {zone_id, 1},
          {0.0, 0.0, 0.0},
          100.0,
          120.0,
          MapSet.new(),
          MapSet.new()
        )

      assert_receive {:ev, :slow, %{view_diff_count: 1, view_diff_us: us}, _}, 5_000
      assert us >= 0
    end)
  end
end
