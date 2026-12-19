defmodule BezgelorData.DoorAnimPrerequisiteTest do
  @moduledoc """
  The client draws a door in the look its server sends (StandState) only while the Creature2 row's animation
  prerequisite holds: `prerequisiteIdAnimState`, evaluated as a condition on the player. Creature2 23591
  "Shiphand Door - W1319", Outpost M-13's own bridge door, names 4106 ("level < 1"), which never holds, so the
  client kept the door drawn shut although the server sent it open (issue #965). A door the instance documents
  spawn open (`entity_type` 4, `open: true`) must therefore use a Creature2 whose animation prerequisite is 0.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Instances, Store}

  defp open_doors do
    for doc <- Instances.all(),
        difficulty <- [:normal, :veteran],
        s <- Instances.spawns(doc, difficulty),
        s.entity_type == 4,
        s.open,
        do: {doc["slug"], difficulty, s}
  end

  test "every door the instance documents spawn open has no animation prerequisite" do
    doors = open_doors()
    assert doors != [], "no instance document spawns a door open: this test would check nothing"

    for {slug, difficulty, s} <- doors do
      assert {:ok, row} = Store.get_creature_full(s.creature_id),
             "#{slug} #{s.id} (#{difficulty}): Creature2 #{s.creature_id} is not in the client table"

      prerequisite = Map.get(row, :prerequisiteIdAnimState) || 0

      assert prerequisite == 0,
             "#{slug} #{s.id} (#{difficulty}) spawns Creature2 #{s.creature_id} open, but its " <>
               "prerequisiteIdAnimState is #{prerequisite}: the client keeps that door drawn shut"
    end
  end
end
