defmodule BezgelorWorld.LiveEvents.WinterfestSnowblowerUnitsTest do
  @moduledoc """
  Snowblower Stoppage (Quest2 10034 Dominion in Illium, 10035 Exile in Thayd): the second
  objective (QuestObjective 19132 / 21154, type 10, count 6) asks for six jumpstarts of "stalled
  Snowblowers" (Creature2 70903; TargetGroup 12985 is a type 1 group of that one creature).

  The client marks the places of those units with the objective's indicator locations
  (`worldLocationsIdIndicator00..`): four for 19132 (WorldLocation2 50224-50227, areas of radius
  100-110 m in Illium's WorldZone 2194) and two for 21154 (51193 and 51194, WorldZone 2554 in
  Thayd). Four and two places cannot be six units: the other jumpstarts must come from a unit
  that can be used again (the zone test of the task). What this file holds is the first red
  test: a unit stands at every place the client marks. In Illium the fourth (50227) has none.
  """
  use ExUnit.Case, async: true

  @spawns Path.expand("../../../bezgelor_data/priv/data/designed_live_event_spawns.json", __DIR__)
  @snowblower 70_903

  # quest => {world, city, the indicator locations of the counted objective}
  @quests %{
    10_034 => {22, "Illium", [50_224, 50_225, 50_226, 50_227]},
    10_035 => {51, "Thayd", [51_193, 51_194]}
  }

  defp winterfest_spawns do
    @spawns |> File.read!() |> Jason.decode!() |> get_in(["events", "winterfest", "spawns"])
  end

  for {quest, {world, city, markers}} <- @quests, marker <- markers do
    test "Snowblower Stoppage #{quest}: a stalled Snowblower stands at the client's place #{marker} in #{city}" do
      stands_there? =
        Enum.any?(winterfest_spawns(), fn s ->
          s["creature_id"] == @snowblower and s["world_id"] == unquote(world) and
            String.contains?(s["basis"], "marker WorldLocation2 #{unquote(marker)} ")
        end)

      assert stands_there?,
             "quest #{unquote(quest)}: the client marks WorldLocation2 #{unquote(marker)} for the " <>
               "stalled Snowblowers (creature #{@snowblower}), but none is placed there in #{unquote(city)}"
    end
  end
end
