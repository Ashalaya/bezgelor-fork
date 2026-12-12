defmodule BezgelorWorld.Quest.SquirgEggTest do
  @moduledoc """
  "Walking on Eggshells" (5536, objective 8282) and "Walking on Eggshells" (5723, objective 8538),
  Whitevale, Squirg Cave.

  Both objectives are ActivateEntity rows with no `data` and no TargetGroup. Their texts name the unit
  to deal with: "Squash $m(creature=24352) in the Squirg Cave". The Squirg Egg 24352 (Creature2 row
  "Squirg Egg - Whitevale Tract 3.2 - BB2") has no activate spell, so nothing on the unit can be used,
  and no rule of the client rows credits a squash. Players stop at this step. Designed reading: a
  squash is a kill of the egg (`ObjectiveRules`, `@designed_credit_units`). Switch:
  `config :bezgelor_world, squirg_egg_credit: false`.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @squirg_egg 24_352
  @accepted 1

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp matches_kill?(objective, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {:kill, creature_id},
        Relations.target_groups(creature_id)
      )

  defp kill(quest_id, creature_id) do
    player = %{
      character: %{id: nil, level: 25},
      quests: QuestLog.new([%{id: quest_id, state: @accepted, objectives: [0]}]),
      guid: 1
    }

    {player, _out} = PlayerQuests.creature_killed(player, creature_id)

    %{objectives: progress} = Enum.find(QuestLog.active(player.quests), &(&1.id == quest_id))
    progress
  end

  test "Walking on Eggshells: killing a Squirg Egg advances objective 8282" do
    assert matches_kill?(objective(5536, 8282), @squirg_egg)
  end

  test "Walking on Eggshells (5723): killing a Squirg Egg advances objective 8538" do
    assert matches_kill?(objective(5723, 8538), @squirg_egg)
  end

  test "a kill of a Squirg Egg progresses Walking on Eggshells" do
    assert [progress] = kill(5536, @squirg_egg)
    assert progress > 0
  end

  test "the Squirg Egg is a kill target, so the player can fight it" do
    assert Faction.kill_target?(@squirg_egg)
  end

  test "with the switch off, a kill of a Squirg Egg does not advance the objective" do
    Application.put_env(:bezgelor_world, :squirg_egg_credit, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :squirg_egg_credit) end)

    refute matches_kill?(objective(5536, 8282), @squirg_egg)
  end
end
