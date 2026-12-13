defmodule BezgelorWorld.Lore.DatacubeSpawnsTest do
  @moduledoc """
  Datacubes the world capture has no unit of stand at their own WorldLocation2
  (`BezgelorWorld.Lore.DatacubeSpawns`). Report 2520 (#1936): "DATACUBE: Manual Override"
  (Creature2 26960, Datacube 119) was missing from Engineering Sublevel Theta in Levian Bay;
  the client places it at WorldLocation2 47955 (world 1387), 4 m from where the reporter stood.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Lore.DatacubeSpawns
  alias BezgelorWorld.Zone.Creatures

  @levian_bay 1387
  @manual_override 26960
  # WorldLocation2 47955
  @manual_override_place [-1957.0995, -1004.736, -6186.7295]
  # Where the reporter of 2520 stood.
  @reporter [-1952.9, -1004.7, -6186.7]

  # Northern Wilds: "DATACUBE: Decelerated Gestation" (22286, Datacube 52), which a map script
  # places, and the captured "DATACUBE: Primal Disruptor" (11098, Datacube 5).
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

  test "a datacube a map script places, and a captured one, are not placed by the rule" do
    rule = for d <- DatacubeSpawns.spawn_defs(@northern_wilds), do: d.creature_id
    refute @decelerated_gestation in rule
    refute @primal_disruptor in rule

    {:ok, defs, _designed} = Creatures.world_spawn_defs(@northern_wilds)
    assert [_captured] = for(d <- defs, d.creature_id == @primal_disruptor, do: d)
  end
end
