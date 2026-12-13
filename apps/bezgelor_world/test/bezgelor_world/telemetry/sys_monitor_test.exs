defmodule BezgelorWorld.Telemetry.SysMonitorTest do
  @moduledoc """
  The VM's long garbage collections and scheduler stalls are named, with the zone they belong to,
  so one shared stall can be told from one zone's own collection.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorWorld.Telemetry.SysMonitor

  describe "monitor_options/1" do
    test "only the events with a threshold" do
      assert SysMonitor.monitor_options(
               long_gc_ms: 100,
               long_schedule_ms: 50,
               large_heap_words: nil
             ) ==
               [long_gc: 100, long_schedule: 50]

      assert SysMonitor.monitor_options(long_gc_ms: 0, long_schedule_ms: nil, large_heap_words: 9) ==
               [large_heap: 9]

      assert SysMonitor.monitor_options(
               long_gc_ms: nil,
               long_schedule_ms: nil,
               large_heap_words: nil
             ) == []
    end
  end

  describe "describe/1" do
    test "a zone instance is named by its zone" do
      parent = self()

      pid =
        spawn_link(fn ->
          {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {51, 4242}, nil)
          send(parent, :registered)
          Process.sleep(:infinity)
        end)

      assert_receive :registered
      assert SysMonitor.describe(pid) == "zone 51/4242"
    end

    test "another process by its registered name, else its initial call" do
      assert SysMonitor.describe(Process.whereis(BezgelorWorld.Telemetry)) =~
               "BezgelorWorld.Telemetry"

      pid = spawn_link(fn -> Process.sleep(:infinity) end)
      assert SysMonitor.describe(pid) =~ "erlang"
    end
  end

  describe "the monitor" do
    @tag timeout: 60_000
    test "a collection past the threshold is logged with its zone and sent as telemetry" do
      parent = self()
      handler = "sys-monitor-test-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler,
        [:bezgelor, :sysmon, :long_gc],
        fn _event, measurements, metadata, _ ->
          send(parent, {:long_gc, measurements, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      # The monitor is one per node: take it for this test, and give it back after.
      previous = :erlang.system_monitor()
      on_exit(fn -> restore(previous) end)

      {:ok, monitor} =
        SysMonitor.start_link(
          name: :sys_monitor_test,
          enabled: true,
          long_gc_ms: 5,
          long_schedule_ms: nil,
          large_heap_words: nil
        )

      zone =
        spawn_link(fn ->
          {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {51, 4243}, nil)
          # A heap of several million words with live data, so a full sweep copies it.
          data = for i <- 1..3_000_000, do: {i, i}
          send(parent, :ready)

          receive do
            :sweep ->
              :erlang.garbage_collect()
              send(parent, {:swept, length(data)})
          end

          Process.sleep(:infinity)
        end)

      assert_receive :ready, 30_000

      log =
        capture_log(fn ->
          for _ <- 1..5, do: :erlang.garbage_collect(zone)

          assert_receive {:long_gc, %{duration_ms: ms, heap_words: words},
                          %{name: "zone 51/4243"}},
                         10_000

          assert ms >= 5
          assert words > 0
        end)

      assert log =~ "[SysMon] long_gc zone 51/4243:"
      GenServer.stop(monitor)
    end
  end

  defp restore({pid, options}) when is_pid(pid), do: :erlang.system_monitor(pid, options)
  defp restore(_none), do: :erlang.system_monitor(:undefined)
end
