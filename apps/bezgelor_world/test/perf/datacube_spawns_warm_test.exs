defmodule BezgelorWorld.Perf.DatacubeSpawnsWarmTest do
  @moduledoc """
  The datacubes the capture lacks (`BezgelorWorld.Lore.DatacubeSpawns`) are built once. The build reads
  every world's spawns (`Store.get_all_spawn_zones/0`), which are copied whole to the reader; at the
  1.2.3 start the zones loading together each built it, and two idle zones kept about 1 GB of garbage
  each. Callers that ask together wait for one build, and `Zone.Manager.initialize_zones/0` makes that
  build (`DatacubeSpawns.warm/0`) before any zone starts.
  """
  # async: false: call counting is global to the node, and the table is erased and rebuilt.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Lore.DatacubeSpawns

  @key {DatacubeSpawns, :all}
  @mfa {Store, :get_all_spawn_zones, 0}

  defp counting(fun) do
    :erlang.trace_pattern(@mfa, true, [:call_count])
    fun.()
    {:call_count, n} = :erlang.trace_info(@mfa, :call_count)
    :erlang.trace_pattern(@mfa, false, [:call_count])
    n
  end

  defp together(n, fun),
    do:
      1..n
      |> Task.async_stream(fn _ -> fun.() end, max_concurrency: n, timeout: 120_000)
      |> Enum.map(&elem(&1, 1))

  test "callers that ask before the table is kept build it once and get the same table" do
    expected = DatacubeSpawns.all()
    assert map_size(expected) > 0
    :persistent_term.erase(@key)

    reads =
      counting(fn -> assert together(8, &DatacubeSpawns.all/0) == List.duplicate(expected, 8) end)

    assert reads == 1
  end

  test "after warm/0 a zone's datacubes read no world's spawns" do
    expected = DatacubeSpawns.all()
    :persistent_term.erase(@key)
    assert DatacubeSpawns.warm() == :ok

    reads =
      counting(fn ->
        together(8, fn -> Enum.map(Map.keys(expected), &DatacubeSpawns.spawn_defs/1) end)
      end)

    assert reads == 0
    assert DatacubeSpawns.all() == expected
  end
end
