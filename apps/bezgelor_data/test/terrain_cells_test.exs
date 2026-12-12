defmodule BezgelorData.TerrainCellsTest do
  @moduledoc """
  A line of sight's samples (`Terrain.heights/2`) read each terrain cell once: not once a sample, and
  not again for the next line over the same ground. The heights are those of `Terrain.height/3`, which
  reads the file for each point.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Terrain

  # 64 * 512: the map's origin, so that world {0, 0} is the first cell of grid {64, 64}.
  @grid {64, 64}
  @cell_bytes 17 * 17 * 2

  setup do
    dir = Path.join(System.tmp_dir!(), "bezgelor_cells_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    map = "CellsTest"
    write(Path.join(dir, map <> ".bzt"))
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)

    {:ok, map: map}
  end

  # One grid with all its 256 cells but cell 2 (a hole), each with heights of its own.
  defp write(path) do
    {gx, gz} = @grid
    header = <<"BZTR", 1::little-32>>
    grid_at = byte_size(header) + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    offsets =
      for i <- 0..(128 * 128 - 1), into: <<>> do
        offset = if i == gz * 128 + gx, do: grid_at, else: 0
        <<offset::little-32>>
      end

    cells =
      for c <- 0..255, into: <<>> do
        offset = if c == 2, do: 0, else: cells_at + c * @cell_bytes
        <<offset::little-32>>
      end

    heights =
      for c <- 0..255, v <- 0..288, into: <<>>, do: <<16_384 + c * 8 + rem(v, 40)::little-16>>

    File.write!(path, header <> offsets <> cells <> heights)
  end

  # A 15 m line inside the first cell, a sample a metre.
  defp line, do: for(i <- 0..15, do: {2.0 + i, 3.0})

  # The file reads of `fun`, by this process.
  defp reads(fun) do
    test = self()
    tracer = spawn_link(fn -> count(test, 0) end)
    :erlang.trace_pattern({:file, :pread, 3}, true, [])
    :erlang.trace(self(), true, [:call, {:tracer, tracer}])
    result = fun.()
    :erlang.trace(self(), false, [:call])
    ref = :erlang.trace_delivered(self())
    assert_receive {:trace_delivered, _, ^ref}
    :erlang.trace_pattern({:file, :pread, 3}, false, [])
    send(tracer, :total)
    assert_receive {:total, n}
    {result, n}
  end

  defp count(test, n) do
    receive do
      {:trace, _, :call, _} -> count(test, n + 1)
      :total -> send(test, {:total, n})
    end
  end

  test "one line reads its cell once, and the next over it reads nothing", %{map: map} do
    {first, reads_first} = reads(fn -> Terrain.heights(map, line()) end)
    {second, reads_second} = reads(fn -> Terrain.heights(map, line()) end)

    assert first == Enum.map(line(), fn {x, z} -> Terrain.height(map, x, z) end)
    assert second == first
    assert Enum.all?(first, &is_float/1)
    # The header, the grid's offset, the cell's offset and the cell.
    assert reads_first <= 4, "#{reads_first} reads for 16 samples of one cell"
    assert reads_second == 0, "#{reads_second} reads for the same line again"
  end

  test "the heights are those of a read of each point, over holes, borders and off the map", %{
    map: map
  } do
    :rand.seed(:exsss, {7, 8, 9})
    spread = fn -> :rand.uniform() * 700.0 - 100.0 end

    points =
      [{70.0, 3.0}, {32.0, 32.0}, {31.999, 0.0}, {600.0, 3.0}, {-40_000.0, 0.0}] ++
        for _ <- 1..3_000, do: {spread.(), spread.()}

    expected = Enum.map(points, fn {x, z} -> Terrain.height(map, x, z) end)
    assert Enum.any?(expected, &is_nil/1) and Enum.any?(expected, &is_float/1)

    assert Terrain.heights(map, points) == expected
    assert points |> Enum.chunk_every(7) |> Enum.flat_map(&Terrain.heights(map, &1)) == expected
  end

  test "the cells a process keeps are bounded", %{map: map} do
    for z <- 0..15, x <- 0..15, do: Terrain.heights(map, [{x * 32.0 + 1, z * 32.0 + 1}])
    for i <- 1..3_000, do: Terrain.heights(map, [{-30_000.0 + i * 32.0, 1.0}])

    assert Terrain.cells_kept() <= 1_024
  end

  test "a map with no file is nil, and is looked for again", %{map: map} do
    assert Terrain.heights("NoSuchMap", line()) == Enum.map(line(), fn _ -> nil end)
    assert Terrain.heights("NoSuchMap", line()) == Enum.map(line(), fn _ -> nil end)
    assert is_float(hd(Terrain.heights(map, line())))
  end
end
