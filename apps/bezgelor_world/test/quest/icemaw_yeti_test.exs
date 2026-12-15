defmodule BezgelorWorld.Quest.IcemawYetiTest do
  @moduledoc """
  "Yeti Extermination" (4536), objective 6176 "Kill Yeti in Icemaw Cavern": KillTargetGroups with `data`
  1584, a type 9 group of 16040-16042, which are "Cave Entrance" discovery units, not yetis. Killing the
  cavern's Icemaw yetis gave nothing (player reports 1232 and 1598). TargetGroup 1894 lists the Icemaw
  yetis: Alpha 16630, Mauler 16631, Frostclaw 16632, the three the archived page of the quest lists. They
  take the place of the group's members (`BezgelorData.UnitNameGroups`, GitHub 1021).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @frostclaw 16_632

  defp objective do
    {:ok, info} = Info.get(4536)
    Enum.find(info.objectives, &(&1.id == 6176))
  end

  defp matches?(id),
    do: ObjectiveRules.matches?(objective(), {:kill, id}, Relations.target_groups(id))

  defp kill(creature_id, times) do
    player = %{
      character: %{id: nil, level: 6},
      quests: QuestLog.new([%{id: 4536, state: 1, objectives: [0, 0]}]),
      guid: 1
    }

    player =
      Enum.reduce(1..times, player, fn _, player ->
        {player, _out} = PlayerQuests.creature_killed(player, creature_id)
        player
      end)

    Enum.find(QuestLog.active(player.quests), &(&1.id == 4536)).objectives
  end

  test "four Icemaw Frostclaws finish the yeti step (dynamic: per mille)" do
    assert [1000, 0] = kill(@frostclaw, 4)
  end

  test "the Mauler and the Alpha are yetis too; the cave entrances are not" do
    for id <- [16_630, 16_631, 16_632], do: assert(matches?(id), "creature #{id}")
    for id <- [16_040, 16_041, 16_042], do: refute(matches?(id), "creature #{id}")
  end

  test "controls: the group's stalactite and a Skeech do not count; only a kill does" do
    for id <- [19_173, 11_910], do: refute(matches?(id), "creature #{id}")

    refute ObjectiveRules.matches?(
             objective(),
             {:activate, @frostclaw},
             Relations.target_groups(@frostclaw)
           )
  end

  test "the yetis can be fought for the quest, the cave entrances cannot" do
    for id <- [16_630, 16_631, 16_632], do: assert(Faction.kill_target?(id), "creature #{id}")
    for id <- [16_040, 16_041, 16_042], do: refute(Faction.kill_target?(id), "creature #{id}")
  end
end
