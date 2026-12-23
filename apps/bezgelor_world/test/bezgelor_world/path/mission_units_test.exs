defmodule BezgelorWorld.Path.MissionUnitsTest do
  @moduledoc """
  The units a path mission needs stand in the world: as many as it counts (2450 excepted).

    * Report 3533 (#3057): "RESCUE OP: Buried Treasure Seekers" (2303) counts six Lopp Burrows and the capture has five.
      The same gap was in the cages of "Exotic Extraterrestrials" (1563, 1676), the Meteor Mashers of "Meteor
      Demolisher" (1533, 1603), the album of "Lingering Night" (1851) and the panels of "Ikthian Probe Data" (3162).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Zone.{Creatures, SpawnOverlap}

  @worlds [22, 51, 426, 870, 990, 1061, 1387, 1421, 1634, 2979]

  setup_all do
    worlds =
      Map.new(@worlds, fn world ->
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
        {kept, _dropped} = SpawnOverlap.reject_overlapping(defs, &Creatures.variant_key/1)
        {world, Enum.group_by(kept, & &1.creature_id)}
      end)

    %{worlds: worlds}
  end

  defp world_of(mission) do
    case Store.get_world_location(mission.worldLocation2Id00) do
      {:ok, %{worldId: world}} -> world
      _ -> nil
    end
  end

  defp placed(worlds, world, creatures),
    do: Enum.flat_map(creatures, &Map.get(worlds[world], &1, []))

  defp missions, do: Store.list(:path_missions)

  # The square metres of the archive's sightings (x and z cut toward zero), by `{world, Creature2}`.
  @sightings %{
    # Lopp Burrow, Datacube creatures 7214 and 29085
    {22, 39_625} => [
      {3438, -4695},
      {3229, -4902},
      {3407, -4704},
      {3444, -4718},
      {3373, -4986},
      {3355, -4865},
      {3323, -4916},
      {3389, -4927}
    ],
    # Photo Album, 7968
    {51, 34_284} => [{3657, -2702}],
    # Ikthian Data Panel, 6231 and 30355
    {22, 53_122} => [
      {-615, -3634},
      {-623, -3579},
      {-787, -3562},
      {-742, -3518},
      {-838, -3516},
      {-597, -3406},
      {-836, -3597}
    ],
    # Meteor Masher, 15957
    {1421, 28_729} => [
      {3862, -5663},
      {3924, -5663},
      {3966, -5709},
      {3876, -5660},
      {3944, -5672},
      {3976, -5729}
    ],
    # Dustrunner Transit Cage, 3639
    {1421, 28_868} => [
      {3298, -5700},
      {3343, -5709},
      {3305, -5762},
      {3351, -5719},
      {3282, -5709},
      {3295, -5753},
      {3300, -5690},
      {3319, -5714}
    ]
  }

  test "the units of these missions stand on the archive's places", %{worlds: worlds} do
    for {{world, creature}, seen} <- @sightings do
      places =
        for %{position: [x, _y, z]} <- placed(worlds, world, [creature]), do: {trunc(x), trunc(z)}

      assert Enum.sort(places) == Enum.sort(seen), "creature #{creature} of world #{world}"
    end
  end

  # "DEMOLITION: Transistor Tamperin'": its target 48878 has no Creature2 row.
  @no_units [2450]

  test "an activation mission has as many units as it counts", %{worlds: worlds} do
    short =
      for mission <- missions(),
          world = world_of(mission),
          is_map_key(worlds, world),
          {kind, target} when kind in [:activate, :activate_checklist] <- [
            Missions.driver(mission)
          ],
          creatures =
            Enum.uniq([
              Map.get(target, :creature2Id, 0)
              | Paths.target_group_creatures(target.targetGroupId)
            ]) -- [0],
          units = length(placed(worlds, world, creatures)),
          units < Missions.needed(target),
          do: {mission.id, units, Missions.needed(target)}

    assert Enum.sort(for {mission, _, _} <- short, do: mission) == @no_units, inspect(short)
  end

  test "the added cages and data panels stand in place of the map's own props", %{worlds: worlds} do
    for {world, creature, count} <- [{1421, 28_868, 8}, {22, 53_122, 7}] do
      units = placed(worlds, world, [creature])
      props = for unit <- units, do: unit[:active_prop_id]
      assert length(props) == count
      assert Enum.all?(props, &(is_integer(&1) and &1 > 0)), inspect(props)
      assert props == Enum.uniq(props)
    end
  end
end
