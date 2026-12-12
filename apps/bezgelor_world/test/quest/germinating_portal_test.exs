defmodule BezgelorWorld.Quest.GerminatingPortalTest do
  @moduledoc """
  Reports 1305 and 1771: "Germinating Concern" (quest 9705, Algoroc, world 51) gives no portal after
  it is accepted. Its first step, QuestObjective 18624 (EnterZone 4382), says "Use the Portal" at the
  objective's own marker WorldLocation2 47630. The portal is Creature2 66038 (CreationTypeEnum 14,
  activate spell 75558, Teleport), which has no captured spawn and no designed spawn, so nothing
  stands there to use. The designed spawn is hand-written at that marker (designed_scenery.json).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @world 51
  @portal 66_038
  @marker {3708.008789, -839.641724, -1679.969849}

  test "the Germinating Concern portal stands at its objective's marker, for quest 9705" do
    spawns = for s <- DesignedSpawns.for_world(@world), s.creature_id == @portal, do: s

    assert [spawn] = spawns
    assert spawn.quest_id == 9705
    assert spawn.entity_type == 14
    {x, y, z} = List.to_tuple(spawn.position)
    {mx, my, mz} = @marker
    assert abs(x - mx) < 0.01 and abs(y - my) < 0.01 and abs(z - mz) < 0.01
  end
end
