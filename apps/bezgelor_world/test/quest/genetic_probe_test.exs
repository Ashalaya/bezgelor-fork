defmodule BezgelorWorld.Quest.GeneticProbeTest do
  @moduledoc """
  "Activate the Genetic Analysis Probe" (7753 objective 14398, 8075 objective 14588): CompleteEvent rows
  whose `data` 419 is the Hycrest Insurrection adventure, run in another world. Using the probe (Creature2
  39208, whose anim state names these two quests) gave nothing (player reports 670 and 1996).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @probe 39_208
  @quests [{7753, 14_398}, {8075, 14_588}]

  defp objective(quest, id) do
    {:ok, info} = Info.get(quest)
    Enum.find(info.objectives, &(&1.id == id))
  end

  defp activate(quest) do
    player = %{
      character: %{id: nil, level: 39},
      quests: QuestLog.new([%{id: quest, state: 1, objectives: [0]}]),
      guid: 1
    }

    {player, _out} = PlayerQuests.activated(player, @probe)
    Enum.find(QuestLog.active(player.quests), &(&1.id == quest))
  end

  test "using the probe finishes each quest's step" do
    for {quest, _} <- @quests do
      assert %{state: 2, objectives: [1]} = activate(quest), "quest #{quest}"
    end
  end

  test "controls: only a use of the probe counts, and only for these two steps" do
    for {quest, id} <- @quests do
      for event <- [{:kill, @probe}, {:interact, @probe}, {:activate, 39_205}] do
        refute ObjectiveRules.matches?(objective(quest, id), event, Relations.target_groups(elem(event, 1))),
               inspect({quest, event})
      end
    end
  end

  test "switched off, the probe gives nothing" do
    Application.put_env(:bezgelor_world, :genetic_probe_credit, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :genetic_probe_credit) end)

    for {quest, id} <- @quests do
      refute ObjectiveRules.matches?(objective(quest, id), {:activate, @probe}, [])
    end
  end
end
