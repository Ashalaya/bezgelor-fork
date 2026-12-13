defmodule BezgelorWorld.Quest.ColdburrowSkeechTest do
  @moduledoc """
  Report 74: Coldburrow Cavern (world 426) is "pretty empty ... once you're deep inside there's no mobs
  nor quest objectives". Indigenous Intelligence (quest 3668) step 4791 is "Kill Skeech inside Coldburrow
  Cavern": a kill of 5 from TargetGroup 7293 (Skeech 7292 and 960) at the step's marker WorldLocation2 8858.
  No captured spawn of either Skeech exists anywhere, so there is nothing to kill there. The cavern is
  underground: the marker's own height (the cave floor) is used, not the terrain map.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @world 426
  @marker {4906.8, -709.2, -5679.3}

  test "the Skeech of Coldburrow Cavern stand at the kill marker of quest 3668" do
    spawns = for s <- DesignedSpawns.for_world(@world), s.quest_id == 3668, s.creature_id == 7292, do: s
    ids = Enum.map(spawns, & &1.creature_id) |> Enum.sort()

    assert ids == [7292, 7292]

    for s <- spawns do
      {x, y, z} = List.to_tuple(s.position)
      {mx, my, mz} = @marker
      assert abs(x - mx) < 5.0 and abs(y - my) < 0.5 and abs(z - mz) < 5.0
      assert s.respawn_time_ms > 0
    end
  end
end
