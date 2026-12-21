defmodule BezgelorWorld.Quest.FinishedQuestStepsTest do
  @moduledoc """
  "Complete maximum-level Episodic and Daily Quests" (Weekly Elder Gem Questing Bonus 9816) and "Complete 5 level 50
  quests" (Choose Your Own Adventure 9948): handing in a quest moves them.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{FinishedQuestSteps, Info, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @weekly 9816
  @contract 9948

  # Level 50: Graylight's Golden Touch (episode), Graylight's Golden Rule (a daily task), A Missing Prospector (a task
  # that is no daily), Down in the Dregs (a contract). Gallow's Departed is of level 9.
  @episode 6246
  @daily_task 6252
  @task 6244
  @other_contract 9880
  @low 4023

  defp info!(id) do
    {:ok, info} = Info.get(id)
    info
  end

  defp step(id), do: hd(info!(id).objectives)

  defp counts(finished),
    do: for(id <- [@weekly, @contract], do: FinishedQuestSteps.counts?(step(id), info!(finished)))

  test "the client has two such steps, and they are these quests'" do
    ids =
      for %{type: 39} = row <- Store.list(:quest_objectives),
          do: Map.get(row, :id) || Map.get(row, :ID)

    assert Enum.sort(ids) == Enum.sort([step(@weekly).id, step(@contract).id])
    assert {step(@weekly).count, step(@contract).count} == {70, 5}
  end

  test "which quests count for which step" do
    assert counts(@episode) == [true, true]
    assert counts(@daily_task) == [true, true]
    assert counts(@task) == [false, true]
    assert counts(@other_contract) == [false, false]
    assert counts(@low) == [false, false]
  end

  test "handing in a level 50 quest moves both by one; a refused hand-in moves neither" do
    player = player(@episode, 2)
    {player, _} = PlayerQuests.complete(player, @episode, 0, false, %{visible_creatures: []})
    assert progress(player) == {0, 0}

    {player, out} = hand_in(player, @episode)
    assert QuestLog.quest_state(player.quests, @episode) == 3
    assert progress(player) == {1, 1}
    assert Enum.count(out, &match?({:player, :server_quest_objective_update, _}, &1)) >= 2

    # The quest is done: sent again, it counts for nothing.
    {player, _} = hand_in(player, @episode)
    assert progress(player) == {1, 1}
  end

  test "handing in a low quest moves neither" do
    {player, _} = hand_in(player(@low, 2), @low)
    assert QuestLog.quest_state(player.quests, @low) == 3
    assert progress(player) == {0, 0}
  end

  defp player(quest_id, state) do
    done = for o <- info!(quest_id).objectives, do: Info.max_progress(o)

    quests = [
      %{id: @weekly, state: 1, flags: 2, objectives: [0], reset: nil},
      %{id: @contract, state: 1, flags: 2, objectives: [0], reset: nil},
      %{id: quest_id, state: state, flags: 2, objectives: done, reset: nil}
    ]

    %{
      character: %{id: nil, level: 50, race: 1, class: 1, faction_id: 167},
      quests: QuestLog.new(quests)
    }
  end

  # At its receiver, or by communicator when the quest is handed in that way.
  defp hand_in(player, quest_id) do
    info = info!(quest_id)
    receivers = Relations.receivers(quest_id)
    call? = receivers == [] and (Info.communicator_received?(info) or Info.call_turn_in?(info))
    PlayerQuests.complete(player, quest_id, 0, call?, %{visible_creatures: receivers})
  end

  defp progress(player) do
    of = fn id -> hd(player.quests.quests[id].objectives) end
    {of.(@weekly), of.(@contract)}
  end
end
