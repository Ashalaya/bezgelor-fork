defmodule BezgelorWorld.Quest.BugZapperTest do
  @moduledoc """
  "Bug Zapper" (6891, GitHub #1447). After the operation manual (12822) comes 12587, "Recalibrate the
  Electric Defense Perimeter Stations in Mistymurk Camp in this order: 4, 2, 5, 1, 3": ActivateEntity,
  `data` 0, count 1, TargetGroup 3865 = EDP Station 1-5 (Creature2 32572, 32744, 32745, 32746, 32747) and
  the station's combat vignette (33158). With count 1, the first station of the group completed the quest.
  The order is the objective's text; the station's number is its name ("EDP Station 4").
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 6891
  @stations %{1 => 32_572, 2 => 32_744, 3 => 32_745, 4 => 32_746, 5 => 32_747}

  defp player(objectives) do
    %{
      character: %{id: nil, level: 9, race: 1, class: 1, faction_id: 166},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}]),
      guid: 1
    }
  end

  defp press(numbers, objectives \\ [1, 0]) do
    player =
      Enum.reduce(numbers, player(objectives), fn n, player ->
        {player, _out} = PlayerQuests.activated(player, @stations[n], {:unit, 9000 + n}, nil)
        player
      end)

    Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))
  end

  test "the objective's order is read from its text and the stations' names" do
    {:ok, objective} = BezgelorData.Store.get_quest_objective(12_587)

    assert ObjectiveRules.activation_order(%{id: 12_587, type: 5, target_group: 3865}) ==
             Enum.map([4, 2, 5, 1, 3], &@stations[&1])

    assert objective.count == 1
  end

  test "the first station alone does not complete the quest" do
    assert %{state: 1, objectives: [1, 0]} = press([4])
  end

  test "the five stations in the order of the text complete it" do
    assert %{state: 2, objectives: [1, 1]} = press([4, 2, 5, 1, 3])
  end

  test "the five stations in another order do not" do
    assert %{state: 1, objectives: [1, 0]} = press([1, 2, 3, 4, 5])
  end

  test "a wrong station starts the order again" do
    assert %{state: 1, objectives: [1, 0]} = press([4, 2, 3, 5, 1, 3])
    assert %{state: 2, objectives: [1, 1]} = press([4, 2, 3, 4, 2, 5, 1, 3])
  end

  test "before the manual is found the stations count nothing" do
    assert %{state: 1, objectives: [0, 0]} = press([4, 2, 5, 1, 3], [0, 0])
  end

  test "the day-one bot and the sweep plan the stations in that order" do
    {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
    recalibrate = Enum.find(info.objectives, &(&1.id == 12_587))

    assert BezgelorWorld.DayOne.Knowledge.plan(recalibrate) ==
             {:activate, Enum.map([4, 2, 5, 1, 3], &@stations[&1])}
  end

  test "an objective without an order in its text has none" do
    assert ObjectiveRules.activation_order(%{id: 12_822, type: 12, target_group: 7519}) == nil
  end
end
