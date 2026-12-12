defmodule BezgelorWorld.Quest.GroundswellTownTest do
  @moduledoc """
  Reports 1214, 1773, 1957 and 1982: "the enemies do not appear in the village" / "the mobs dont spawn in
  town to kill, and the mobs outside town dont count". Tempest Refuge (quest 4753, step 6591) is "Kill
  Groundswell Operatives, Medics, and Sappers in Tempest Refuge": a kill of 6 from TargetGroup 2055, whose
  three markers (WorldLocation2 12921, 12924, 12926, world 51) stand in the town. Every captured member
  stands 100 m or more from those markers, outside the town, so none is in the town to kill.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @world 51
  @quest 4753
  @group [17_525, 17_526, 17_527, 17_669, 17_538, 21_222]
  @markers [
    {5079.0, -900.0, -2417.0},
    {5077.0, -906.0, -2387.0},
    {5107.0, -903.0, -2333.0}
  ]

  test "members of the Tempest Refuge group stand in the town, at the step's markers" do
    spawns = for s <- DesignedSpawns.for_world(@world), s.quest_id == @quest, do: s
    in_town = for s <- spawns, s.creature_id in @group, do: s

    assert length(in_town) >= 6

    for s <- in_town do
      {x, y, z} = List.to_tuple(s.position)

      near? =
        Enum.any?(@markers, fn {mx, my, mz} ->
          abs(x - mx) < 6.0 and abs(y - my) < 1.0 and abs(z - mz) < 6.0
        end)

      assert near?, "#{s.creature_id} at #{inspect({x, y, z})} is not at a marker"
    end
  end
end
