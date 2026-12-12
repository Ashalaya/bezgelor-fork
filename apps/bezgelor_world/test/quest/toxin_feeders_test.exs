defmodule BezgelorWorld.Quest.ToxinFeedersTest do
  @moduledoc """
  "Toxin Feeders" (5347, objective 7898) and "Neurotoxin Samples" (5348, objective 7911), Whitevale,
  Abandoned XAS Research Cave (player reports 2184, 2185, 2190, 2191).

  Both objectives' client rows name the Blackfrost group (TargetGroup 2351 and 6209: Blackfrost Security
  22680 and Blackfrost Analyst 22681), not the creatures the text asks for. The objective texts name the
  Toxic Fraz 23301 and Toxic Frizlet 23302 ("Kill $m(creature=23301) and $m(creature=23302)", "Collect
  $m(vitem=284) from Toxic Fraz and Frizlets"), and those are the units players are at the quest location
  to fight. Designed reading: the text's units count (`ObjectiveRules`, `@designed_credit_units`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @toxic_fraz 23_301
  @toxic_frizlet 23_302
  @accepted 1

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp matches?(objective, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {:kill, creature_id},
        Relations.target_groups(creature_id)
      )

  defp kill(quest_id, objective_id, creature_id, times) do
    player = %{
      character: %{id: nil, level: 23},
      quests: QuestLog.new([%{id: quest_id, state: @accepted, objectives: [0]}]),
      guid: 1
    }

    player =
      Enum.reduce(1..times, player, fn _, player ->
        {player, _out} = PlayerQuests.creature_killed(player, creature_id)
        player
      end)

    %{objectives: progress} =
      Enum.find(QuestLog.active(player.quests), &(&1.id == quest_id))

    {progress, objective(quest_id, objective_id)}
  end

  test "Toxin Feeders: killing a Toxic Fraz or a Toxic Frizlet advances objective 7898" do
    objective = objective(5347, 7898)
    assert matches?(objective, @toxic_fraz)
    assert matches?(objective, @toxic_frizlet)
  end

  test "Neurotoxin Samples: killing a Toxic Fraz or a Toxic Frizlet advances objective 7911" do
    objective = objective(5348, 7911)
    assert matches?(objective, @toxic_fraz)
    assert matches?(objective, @toxic_frizlet)
  end

  test "a kill of a Toxic Fraz progresses Toxin Feeders" do
    assert {[progress], _} = kill(5347, 7898, @toxic_fraz, 1)
    assert progress > 0
  end

  test "a kill of a Toxic Fraz progresses Neurotoxin Samples" do
    assert {[progress], _} = kill(5348, 7911, @toxic_fraz, 1)
    assert progress > 0
  end
end
