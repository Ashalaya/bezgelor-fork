defmodule BezgelorWorld.StormTheGatesHutsTest do
  @moduledoc """
  "Storm the Gates" (4670), objective 6540 "Use the rockets to destroy murgh huts in Mudraker Roost".
  The hut, Creature2 17332 "Q4670 - Murgh Hut", had no spawn in the captures, NexusForever or the
  client tables, so no hut stood in the Roost (client test 2026-12-11: "I don't see any huts"). Four
  are placed on the quest's four script units (Creature2 17333, WorldLocation2 12818), a guess
  (`designed_scenery.json`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @galeras 51
  @hut 17_332
  @script_unit 17_333

  test "four Murgh huts stand in the Mudraker Roost, each on a script unit of the quest" do
    spawns = DesignedSpawns.for_world(@galeras)
    huts = Enum.filter(spawns, &(&1.creature_id == @hut))
    units = for s <- spawns, s.creature_id == @script_unit, s[:quest_id] == 4670, do: s.position

    assert length(huts) == 4
    assert Enum.all?(huts, &(&1[:quest_id] == 4670 and &1[:designed] == true))
    assert Enum.sort(Enum.map(huts, & &1.position)) == Enum.sort(units)
  end
end
