defmodule BezgelorData.ZoneMapTest do
  @moduledoc """
  WorldZones from a `.bzz` file (`BezgelorData.ZoneMap`): the layout
  `tools/terrain/extract_terrain.py` writes, a cell with one zone and a cell a
  zone border crosses, and `:none` / `:unknown` where there is nothing to read.
  With the generated maps present, also points where a real client stood, with the
  zone the log gives for each.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.ZoneMap

  # A :logger handler that sends each warning to the test (capture_log formats with the app's
  # formatter, which this app's own test run does not have).
  defmodule LogSink do
    def log(%{msg: msg}, %{config: %{pid: pid}}) do
      text =
        case msg do
          {:string, s} -> IO.iodata_to_binary(s)
          {format, args} when is_list(args) -> :io_lib.format(format, args) |> IO.iodata_to_binary()
          _ -> ""
        end

      send(pid, {:zone_map_log, text})
    end
  end

  @tmp Path.join(
         System.tmp_dir!(),
         "bezgelor_zone_map_test_#{System.unique_integer([:positive])}"
       )

  # One area (grid gx, gz) with two cells: cell 0 all zone `uniform`, cell 1
  # (x + 32 m) split at x = 16 m into ids[0] (west) and ids[1] (east).
  def write_map(dir, map, gx, gz, uniform, {west, east}) do
    File.mkdir_p!(dir)
    grid_at = 8 + 128 * 128 * 4
    cell0 = grid_at + 256 * 4
    cell1 = cell0 + 17

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == gz * 128 + gx, do: grid_at, else: 0)::little-32>>

    cell_index =
      for i <- 0..255, into: <<>> do
        <<case(i,
            do: (
              0 -> cell0
              1 -> cell1
              _ -> 0
            )
          )::little-32>>
      end

    squares = for _z <- 0..31, x <- 0..31, into: <<>>, do: <<if(x < 16, do: 0, else: 1)>>

    File.write!(Path.join(dir, map <> ".bzz"), [
      "BZZN",
      <<1::little-32>>,
      grid_index,
      cell_index,
      <<uniform::little-32, 0::little-32, 0::little-32, 0::little-32, 0>>,
      <<west::little-32, east::little-32, 0::little-32, 0::little-32, 1>>,
      squares
    ])
  end

  setup do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)
    ZoneMap.reload()

    on_exit(fn ->
      ZoneMap.reload()

      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  # Grid 72, 59: x 4096..4608, z -2560..-2048. Cell 0 is x 4096..4128, cell 1 x 4128..4160.
  test "a cell's zone, a border inside a cell, nothing outside" do
    write_map(@tmp, "Zones", 72, 59, 101, {201, 202})

    assert ZoneMap.zone("Zones", 4100.0, -2550.0) == {:ok, 101}
    assert ZoneMap.zone("Zones", 4127.9, -2528.1) == {:ok, 101}
    # Cell 1: west of x 4144 (its 16 m) zone 201, east 202.
    assert ZoneMap.zone("Zones", 4130.0, -2550.0) == {:ok, 201}
    assert ZoneMap.zone("Zones", 4143.9, -2530.0) == {:ok, 201}
    assert ZoneMap.zone("Zones", 4144.0, -2550.0) == {:ok, 202}
    assert ZoneMap.zone("Zones", 4159.0, -2529.0) == {:ok, 202}
    # The next cell has no zone data, the next grid isn't there, outside the grids.
    assert ZoneMap.zone("Zones", 4160.5, -2550.0) == :none
    assert ZoneMap.zone("Zones", 3000.0, -2550.0) == :none
    assert ZoneMap.zone("Zones", 40_000.0, 0.0) == :none
  end

  test "a map without a file, a bad file, a world without a map" do
    assert ZoneMap.zone("NoSuchMap", 0.0, 0.0) == :unknown

    File.mkdir_p!(@tmp)
    File.write!(Path.join(@tmp, "Bad.bzz"), "nope")
    assert ZoneMap.zone("Bad", 0.0, 0.0) == :none
    assert ZoneMap.zone_at(999_999, {0.0, 0.0, 0.0}) == :unknown
    assert ZoneMap.zone_at(nil, {0.0, 0.0, 0.0}) == :unknown
  end

  test "zone_at/2 by world (World.assetPath) and available?/1" do
    write_map(@tmp, "Eastern", 72, 59, 101, {201, 202})

    assert ZoneMap.available?()
    assert ZoneMap.available?(51)
    refute ZoneMap.available?(999_999)
    assert ZoneMap.zone_at(51, {4100.0, -900.0, -2550.0}) == {:ok, 101}
  end

  describe "the map files are read once" do
    # The lookup as it was before the cache: open the file, pread the blocks, close it.
    defp reference_zone(map, x, z) do
      tx = x + 64 * 512
      tz = z + 64 * 512
      gx = floor(tx / 512)
      gz = floor(tz / 512)

      case :file.open(String.to_charlist(Path.join(@tmp, map <> ".bzz")), [:read, :raw, :binary]) do
        {:ok, fd} ->
          try do
            if gx in 0..127 and gz in 0..127, do: reference_read(fd, gx, gz, tx, tz), else: :none
          after
            :file.close(fd)
          end

        {:error, _} ->
          :unknown
      end
    end

    defp reference_read(fd, gx, gz, tx, tz) do
      cx = rem(floor(tx / 32), 16)
      cz = rem(floor(tz / 32), 16)

      u32 = fn offset ->
        case :file.pread(fd, offset, 4) do
          {:ok, <<v::little-32>>} -> {:ok, v}
          other -> other
        end
      end

      with {:ok, <<"BZZN", 1::little-32>>} <- :file.pread(fd, 0, 8),
           {:ok, grid} when grid > 0 <- u32.(8 + (gz * 128 + gx) * 4),
           {:ok, cell} when cell > 0 <- u32.(grid + (cz * 16 + cx) * 4),
           {:ok, <<ids::binary-size(16), varied>>} <- :file.pread(fd, cell, 17),
           {:ok, index} <- reference_index(fd, cell, varied, tx, tz),
           <<_::binary-size(index * 4), id::little-32, _::binary>> = ids,
           true <- id > 0 do
        {:ok, id}
      else
        {:ok, <<_::binary-size(8)>>} -> :unknown
        _ -> :none
      end
    end

    defp reference_index(_fd, _cell, 0, _tx, _tz), do: {:ok, 0}

    defp reference_index(fd, cell, _varied, tx, tz) do
      case :file.pread(fd, cell + 17 + rem(floor(tz), 32) * 32 + rem(floor(tx), 32), 1) do
        {:ok, <<index>>} when index in 0..3 -> {:ok, index}
        _ -> :error
      end
    end

    test "a lookup does not open the file again" do
      write_map(@tmp, "Zones", 72, 59, 101, {201, 202})
      file = Path.join(@tmp, "Zones.bzz")

      assert ZoneMap.zone("Zones", 4100.0, -2550.0) == {:ok, 101}

      # The map is held in memory after its first use: the file can go.
      File.rm!(file)
      assert ZoneMap.zone("Zones", 4100.0, -2550.0) == {:ok, 101}
      assert ZoneMap.zone("Zones", 4130.0, -2550.0) == {:ok, 201}
      assert ZoneMap.zone("Zones", 4150.0, -2550.0) == {:ok, 202}
    end

    test "reload/0 reads the files again" do
      write_map(@tmp, "Zones", 72, 59, 101, {201, 202})
      assert ZoneMap.zone("Zones", 4100.0, -2550.0) == {:ok, 101}

      write_map(@tmp, "Zones", 72, 59, 303, {401, 402})
      assert ZoneMap.zone("Zones", 4100.0, -2550.0) == {:ok, 101}

      ZoneMap.reload()
      assert ZoneMap.zone("Zones", 4100.0, -2550.0) == {:ok, 303}
    end

    test "a file that appears after a miss is picked up once the retry delay has passed" do
      Application.put_env(:bezgelor_data, :zone_map_retry_ms, 0)
      on_exit(fn -> Application.delete_env(:bezgelor_data, :zone_map_retry_ms) end)

      assert ZoneMap.zone("Late", 4100.0, -2550.0) == :unknown
      write_map(@tmp, "Late", 72, 59, 101, {201, 202})
      assert ZoneMap.zone("Late", 4100.0, -2550.0) == {:ok, 101}
    end

    test "a miss is not retried before the delay, and is logged once" do
      Application.put_env(:bezgelor_data, :zone_map_retry_ms, 60_000)
      on_exit(fn -> Application.delete_env(:bezgelor_data, :zone_map_retry_ms) end)

      :ok = :logger.add_handler(:zone_map_test, LogSink, %{config: %{pid: self()}})
      on_exit(fn -> :logger.remove_handler(:zone_map_test) end)

      assert ZoneMap.zone("Absent", 4100.0, -2550.0) == :unknown
      assert ZoneMap.zone("Absent", 4100.0, -2550.0) == :unknown
      assert ZoneMap.zone("Absent", 10.0, 10.0) == :unknown

      assert_received {:zone_map_log, text}
      assert text =~ "no zone map for map Absent"
      refute_received {:zone_map_log, _}

      write_map(@tmp, "Absent", 72, 59, 101, {201, 202})
      assert ZoneMap.zone("Absent", 4100.0, -2550.0) == :unknown
      ZoneMap.reload()
      assert ZoneMap.zone("Absent", 4100.0, -2550.0) == {:ok, 101}
    end

    test "the same answers as reading the file, on random points" do
      write_map(@tmp, "Zones", 72, 59, 101, {201, 202})
      # Points in the area (grid 72, 59), the grids beside it, and well outside.
      :rand.seed(:exsss, {1, 2, 3})

      points =
        for _ <- 1..3000 do
          case :rand.uniform(4) do
            1 -> {4096 + :rand.uniform() * 512, -2560 + :rand.uniform() * 512}
            2 -> {4096 + :rand.uniform() * 64, -2560 + :rand.uniform() * 64}
            3 -> {3500 + :rand.uniform() * 1500, -3000 + :rand.uniform() * 1500}
            4 -> {(:rand.uniform() - 0.5) * 80_000, (:rand.uniform() - 0.5) * 80_000}
          end
        end

      for {x, z} <- points do
        assert ZoneMap.zone("Zones", x, z) == reference_zone("Zones", x, z), "at #{x}, #{z}"
      end

      # Every square of the cell with a border, and the cell boundaries.
      for sx <- 0..63, sz <- 0..63 do
        {x, z} = {4128.0 + sx * 0.5, -2560.0 + sz * 0.5}
        assert ZoneMap.zone("Zones", x, z) == reference_zone("Zones", x, z), "at #{x}, #{z}"
      end
    end

    test "a file cut short answers as the file reads did" do
      write_map(@tmp, "Zones", 72, 59, 101, {201, 202})
      file = Path.join(@tmp, "Zones.bzz")
      full = File.read!(file)

      # No squares block, no cell 1, no cell blocks at all, only the header, less than the header.
      for keep <- [
            byte_size(full) - 100,
            byte_size(full) - 1030,
            8 + 128 * 128 * 4 + 100,
            8,
            5,
            0
          ] do
        File.write!(file, binary_part(full, 0, keep))
        ZoneMap.reload()

        for {x, z} <- [{4100.0, -2550.0}, {4130.0, -2550.0}, {4150.0, -2535.0}, {10.0, 10.0}] do
          assert ZoneMap.zone("Zones", x, z) == reference_zone("Zones", x, z),
                 "kept #{keep} bytes, at #{x}, #{z}"
        end
      end
    end
  end

  describe "the generated zone maps" do
    # Needs the zone files of tools/terrain/extract_terrain.py; the test helper
    # excludes :zone_map when they are absent (BezgelorData.DataDir.test_tags/0).
    @describetag :zone_map
    setup do
      Application.delete_env(:bezgelor_data, :terrain_dir)
      :ok
    end

    # Where a real client stood and the zone the log gives for it (logs/dev.log, 2026-10-22:
    # stored with the character, reported by the client, or a teleport's WorldLocation2).
    test "points where a real client stood" do
      for {world, {x, z}, zone} <- [
            {51, {1473.65, -2189.92}, 1571},
            {51, {5176.74, -2305.92}, 1101},
            {51, {3722.56, -4630.96}, 23},
            {426, {4157.86, -5334.99}, 647},
            {22, {-5635.38, -866.85}, 484},
            {3460, {78.07, 430.63}, 5967},
            {3460, {1399.85, 238.02}, 5969}
          ],
          ZoneMap.available?(world) do
        assert ZoneMap.zone_at(world, {x, 0.0, z}) == {:ok, zone}, "world #{world} at #{x}, #{z}"
      end
    end
  end
end
