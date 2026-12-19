defmodule BezgelorWorld.Zone.ExoLab14CagesTest do
  @moduledoc """
  Caged Science (5261), Exo-Lab 14 (Algoroc, world 51). Every objective has the one map marker WorldLocation2 37190, the
  lab's door on the surface (4872.1, -1063.5, -4229.0), and the designed spawns stood the four Cage Panels (35249) in a
  heap on it, about 160 m above the lab the players are sent into, whose floor is at y -1222 to -1229.

  The generator's correction (CORRECTED_PLACES in tools/designed_spawns/generate.py) hangs each panel on its pillar by
  the Eldan Cages, where Jabbithole's users saw it and a client test measured it. The four Eldan Cages (23556) and an
  XAS Scientist in each (23437-23439) stand where the client test measured them (designed_scenery.json); a client test
  had found the cages missing. Using a panel removes its cage and the scientist runs off (`Scripts.ExoLab14Cages`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @algoroc 51
  @door [4872.068, -1063.542, -4228.964]

  # Jabbithole's sightings (x, z), rounded to the unit as Jabbithole stores them.
  @cage_panels [{5170, -4190}, {5172, -4191}, {5172, -4227}, {5174, -4226}]

  # Measured in a client test (x, z, yaw in degrees, then turned half a turn and set 2 m back), within 2.5 m of
  # Jabbithole's sightings.
  @measured_panels [
    {5170.35, -4190.28, 57.52},
    {5171.98, -4191.27, -0.22},
    {5172.81, -4227.83, 94.77},
    {5174.49, -4226.5, -179.73}
  ]

  # Measured in a client test (x, z, yaw in degrees); Jabbithole saw the cages within 2 m of each.
  @cages [
    {5165.28, -4185.47, 0.73},
    {5177.69, -4193.42, 40.14},
    {5180.27, -4223.56, 125.39},
    {5168.57, -4233.61, 147.99}
  ]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  defp yaw([yaw | _]), do: yaw
  defp yaw(rotation) when is_tuple(rotation), do: elem(rotation, 0)

  test "the Cage Panels stand inside the lab where Jabbithole's users saw them, none at the door" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    positions = for d <- defs, d.creature_id == 35_249, do: d.position
    assert length(positions) == 4, inspect(positions)

    for [x, y, z] = position <- positions do
      assert y < -1200, "Cage Panel at #{inspect(position)} is not down in the lab"
      assert dist(position, @door) > 150

      assert Enum.any?(@cage_panels, fn {sx, sz} -> abs(x - sx) <= 2.5 and abs(z - sz) <= 2.5 end),
             "Cage Panel at #{inspect(position)} is not where Jabbithole saw it"
    end
  end

  test "each Cage Panel hangs on its pillar as the client test measured it, all at one height" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    panels = Enum.filter(defs, &(&1.creature_id == 35_249))
    assert length(panels) == 4

    for {px, pz, degrees} <- @measured_panels do
      assert [panel] =
               Enum.filter(panels, fn %{position: [x, _y, z]} ->
                 abs(x - px) < 0.1 and abs(z - pz) < 0.1
               end),
             "no Cage Panel at (#{px}, #{pz})"

      assert [_x, -1224.9, _z] = panel.position
      assert_in_delta yaw(panel.rotation), degrees * :math.pi() / 180, 0.001
      # Sent at its height: the client would lower it onto the floor under it.
      assert Map.get(panel, :keep_height) == true
    end
  end

  test "the four Eldan Cages stand where the client test measured them, each with an XAS Scientist in it" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)

    for ids <- [[23_556], [23_437, 23_438, 23_439]] do
      units = Enum.filter(defs, &(&1.creature_id in ids))
      assert length(units) == 4

      for {cx, cz, degrees} <- @cages do
        assert [unit] =
                 Enum.filter(units, fn %{position: [x, _y, z]} ->
                   abs(x - cx) < 0.1 and abs(z - cz) < 0.1
                 end),
               "#{inspect(ids)} at (#{cx}, #{cz})"

        [_x, y, _z] = unit.position
        assert y > -1227.5 and y < -1226.0
        assert_in_delta yaw(unit.rotation), degrees * :math.pi() / 180, 0.001
      end
    end
  end
end
