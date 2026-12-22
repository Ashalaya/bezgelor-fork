defmodule BezgelorData.Water do
  @moduledoc """
  How deep a point of a world is under water, from the client's own map files.

  A world map's areas (`BezgelorData.Terrain`) carry, per 32 m cell, the triangles of its water
  surfaces (the WAtG chunk): lakes and the sea are flat, rivers slope, and caves may hold water
  under other water. `tools/terrain/extract_terrain.py` writes them as one `<Map>.bzw` per map
  beside the terrain heights.

  The files live in the terrain directory (`BezgelorData.Terrain.dir/0`) and are not part of the
  repository. Where a map has no file, or the point has no water over or under it in the file (water
  that is a prop, not the map's), `depth/2` is `:unknown` and callers keep what they did without.

  A lookup opens the file and reads the cell's surfaces: no process, no memory held. It is made for
  swimmers only, once a second each (`BezgelorWorld.Zone.Breath`).
  """

  alias BezgelorData.Terrain

  @magic "BZWT"
  @version 1
  @grids 128
  @origin 64
  @grid_size 512
  @cell_size 32
  # How far outside a triangle (as a share of it) a point still counts as on it: its edges are shared.
  @edge 1.0e-4

  @doc """
  Metres from `{x, y, z}` in world `world_id` up to the nearest water surface above it: `{:ok, 0.0}`
  when all the water there is below the point, `:unknown` when the map files know no water there.
  """
  @spec depth(non_neg_integer() | nil, {number(), number(), number()} | nil) ::
          {:ok, float()} | :unknown
  def depth(world_id, {_x, _y, _z} = position) when is_integer(world_id) do
    case Terrain.map_name(world_id) do
      nil -> :unknown
      map -> map_depth(map, position)
    end
  end

  def depth(_world_id, _position), do: :unknown

  @doc "As `depth/2`, on map `map` (`\"Western\"`)."
  @spec map_depth(String.t(), {number(), number(), number()}) :: {:ok, float()} | :unknown
  def map_depth(map, {x, y, z}) do
    case surfaces(map, x, z) do
      [] ->
        :unknown

      heights ->
        {:ok,
         heights
         |> Enum.filter(&(&1 > y))
         |> Enum.min(fn -> y end)
         |> Kernel.-(y)
         |> Kernel.*(1.0)}
    end
  end

  @doc "The heights (y) of the water surfaces at `{x, z}` on map `map`, lowest first; `[]` where none is known."
  @spec surfaces(String.t(), number(), number()) :: [float()]
  def surfaces(map, x, z) when is_binary(map) and is_number(x) and is_number(z) do
    tx = x + @origin * @grid_size
    tz = z + @origin * @grid_size
    gx = floor(tx / @grid_size)
    gz = floor(tz / @grid_size)
    path = Path.join(Terrain.dir(), map <> ".bzw")

    with true <- gx in 0..(@grids - 1) and gz in 0..(@grids - 1),
         {:ok, fd} <- :file.open(String.to_charlist(path), [:read, :raw, :binary]) do
      try do
        fd |> read_cell(gx, gz, tx, tz) |> heights(x, z)
      after
        :file.close(fd)
      end
    else
      _ -> []
    end
  end

  # {vertices as a tuple, the triangles' binary}, or nil.
  defp read_cell(fd, gx, gz, tx, tz) do
    cx = rem(floor(tx / @cell_size), 16)
    cz = rem(floor(tz / @cell_size), 16)

    with {:ok, <<@magic, @version::little-32>>} <- :file.pread(fd, 0, 8),
         {:ok, grid} when grid > 0 <- read_u32(fd, 8 + (gz * @grids + gx) * 4),
         {:ok, cell} when cell > 0 <- read_u32(fd, grid + (cz * 16 + cx) * 4),
         {:ok, <<nv::little-16, nt::little-16>>} <- :file.pread(fd, cell, 4),
         vertex_bytes = nv * 12,
         triangle_bytes = nt * 6,
         {:ok, <<vertices::binary-size(vertex_bytes), triangles::binary-size(triangle_bytes)>>} <-
           :file.pread(fd, cell + 4, vertex_bytes + triangle_bytes) do
      points =
        for <<x::little-float-32, y::little-float-32, z::little-float-32 <- vertices>>,
          do: {x, y, z}

      {List.to_tuple(points), triangles}
    else
      _ -> nil
    end
  end

  defp read_u32(fd, offset) do
    case :file.pread(fd, offset, 4) do
      {:ok, <<value::little-32>>} -> {:ok, value}
      other -> other
    end
  end

  defp heights(nil, _x, _z), do: []

  defp heights({points, triangles}, x, z) do
    for(
      <<a::little-16, b::little-16, c::little-16 <- triangles>>,
      height = height(elem(points, a), elem(points, b), elem(points, c), x, z),
      do: height
    )
    |> Enum.sort()
  end

  # The height of triangle a, b, c at {x, z}; nil when the point is not over it.
  defp height({ax, ay, az}, {bx, by, bz}, {cx, cy, cz}, x, z) do
    area = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)

    if abs(area) > 1.0e-9 do
      u = ((bz - cz) * (x - cx) + (cx - bx) * (z - cz)) / area
      v = ((cz - az) * (x - cx) + (ax - cx) * (z - cz)) / area
      w = 1.0 - u - v
      if u >= -@edge and v >= -@edge and w >= -@edge, do: u * ay + v * by + w * cy
    end
  end
end
