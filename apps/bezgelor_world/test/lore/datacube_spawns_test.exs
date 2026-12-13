defmodule BezgelorWorld.Lore.DatacubeSpawnsTest do
  @moduledoc """
  Datacubes the world capture has no unit of stand at their own WorldLocation2
  (`BezgelorWorld.Lore.DatacubeSpawns`). Report 2520 (#1936): "DATACUBE: Manual Override"
  (Creature2 26960, Datacube 119) was missing from Engineering Sublevel Theta in Levian Bay;
  the client places it at WorldLocation2 47955 (world 1387), 4 m from where the reporter stood.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @levian_bay 1387
  @manual_override 26960
  # WorldLocation2 47955
  @manual_override_place [-1957.0995, -1004.736, -6186.7295]
  # Where the reporter of 2520 stood.
  @reporter [-1952.9, -1004.7, -6186.7]

  # Northern Wilds: "DATACUBE: Decelerated Gestation" (22286, Datacube 52, WorldLocation2 47901),
  # and the captured "DATACUBE: Primal Disruptor" (11098, Datacube 5).
  @northern_wilds 426
  @decelerated_gestation 22286
  @primal_disruptor 11098

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "Levian Bay spawns Manual Override at its WorldLocation2, beside where it was reported missing" do
    {:ok, defs, designed} = Creatures.world_spawn_defs(@levian_bay)

    assert [cube] = for(d <- defs, d.creature_id == @manual_override, do: d)
    assert cube in designed
    assert dist(cube.position, @manual_override_place) < 0.01
    assert dist(cube.position, @reporter) < 5.0
  end

  test "a datacube with no captured unit is placed; a captured one is not placed twice" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@northern_wilds)

    assert [gestation] = for(d <- defs, d.creature_id == @decelerated_gestation, do: d)
    assert dist(gestation.position, [5034.6206, -713.3007, -5766.7427]) < 0.01

    assert [_captured] = for(d <- defs, d.creature_id == @primal_disruptor, do: d)
  end
end
