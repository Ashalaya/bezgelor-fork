defmodule BezgelorWorld.Hazard.Areas do
  @moduledoc """
  Where the environmental hazards the client names no place for are
  (`priv/data/hazard_areas.json`, provenance derived).

  The Everstar Grove's Radioactive Pools (hazard 190, world 990) are the ground of the terrain
  layer 644 "EverstarGroveTech_Eldan_Plasma" of the client's Eastern map: the green radioactive
  waste round the Dawngrazer Rampage vista. Each 32-unit cell that uses the layer gives its weight
  (0 to 255) at 34 by 34 vertices, sampled from the cell's blend map; a point is in a pool where the
  weight read bilinearly is at least the area's `threshold` (0.5).

  **Designed** (docs/design/designed-values.md, "Everstar Grove Radioactive Pools"): retail keeps
  the pools somewhere the client data does not say. The layer is the only liquid ground of the
  Everstar Grove with a glow (material 17), a player heard the steps change in the pools, and the
  reading of the blend map was checked at five places measured in the game; the 0.5 limit is a
  choice.
  """

  @key {__MODULE__, :areas}

  @doc "The hazards whose area holds `position` in `world_id`."
  @spec at(non_neg_integer(), {number(), number(), number()}) :: [non_neg_integer()]
  def at(world_id, {x, _y, z}) do
    for %{world_id: ^world_id} = area <- areas(),
        weight(area, x, z) >= area.threshold,
        do: area.hazard_id
  end

  @doc "The worlds that have a hazard area."
  @spec worlds() :: [non_neg_integer()]
  def worlds, do: areas() |> Enum.map(& &1.world_id) |> Enum.uniq()

  @doc "The weight (0 to 1) of an area's ground at `x`, `z`."
  @spec weight(map(), number(), number()) :: float()
  def weight(%{cell_size: size, vertices: n, cells: cells}, x, z) do
    cx = floor(x / size)
    cz = floor(z / size)

    case Map.get(cells, {cx, cz}) do
      nil ->
        0.0

      w ->
        # The vertices are size / (n - 1) apart; the last is on the next cell's edge.
        fx = (x - cx * size) * (n - 1) / size
        fz = (z - cz * size) * (n - 1) / size
        ix = fx |> trunc() |> max(0) |> min(n - 2)
        iz = fz |> trunc() |> max(0) |> min(n - 2)
        tx = fx - ix
        tz = fz - iz
        at = fn i, j -> :binary.at(w, j * n + i) end

        ((at.(ix, iz) * (1 - tx) + at.(ix + 1, iz) * tx) * (1 - tz) +
           (at.(ix, iz + 1) * (1 - tx) + at.(ix + 1, iz + 1) * tx) * tz) / 255
    end
  end

  @doc "The areas, read once."
  @spec areas() :: [map()]
  def areas do
    case :persistent_term.get(@key, nil) do
      nil ->
        areas = load()
        :persistent_term.put(@key, areas)
        areas

      areas ->
        areas
    end
  end

  defp load do
    path = Path.join(Application.app_dir(:bezgelor_data, "priv/data"), "hazard_areas.json")

    with {:ok, body} <- File.read(path),
         {:ok, %{"areas" => areas}} <- Jason.decode(body) do
      Enum.map(areas, fn a ->
        size = a["cell_size"]

        %{
          hazard_id: a["hazard_id"],
          world_id: a["world_id"],
          name: a["name"],
          cell_size: size,
          vertices: a["vertices"],
          threshold: a["threshold"],
          cells:
            Map.new(a["cells"], fn c ->
              {{div(c["x"], size), div(c["z"], size)}, Base.decode64!(c["weights"])}
            end)
        }
      end)
    else
      _ -> []
    end
  end
end
