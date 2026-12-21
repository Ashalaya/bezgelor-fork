defmodule BezgelorWorld.Quest.FinishedQuestSteps do
  @moduledoc """
  The steps that count finished quests: QuestObjective type 39, of which the client has two.

    * "Complete maximum-level Episodic and Daily Quests" (18786, count 70), Weekly Elder Gem Questing Bonus 9816;
    * "Complete 5 level 50 quests" (18982), the contract Choose Your Own Adventure 9948.

  The rows hold a count and nothing else, so what counts is read from the two texts. A quest of level 50 counts for
  both, once each time it is handed in. The weekly bonus asks for episodic and daily ones, so a task (Quest2 type 11)
  counts for it only when it is a daily. Contracts (type 13) count for neither: they are rewards of their own board.

  Designed (docs/design/designed-values.md, Quests).
  """

  alias BezgelorWorld.Quest.Info

  @finish_quests 39
  @episodic_and_daily 18_786

  @max_level 50
  @task 11
  @contract 13
  @daily 1

  @doc "Does handing in the quest `finished` count for `objective`?"
  @spec counts?(map(), Info.t()) :: boolean()
  def counts?(%{type: @finish_quests} = objective, finished) do
    Info.field(finished, :conLevel) >= @max_level and Info.field(finished, :type) != @contract and
      asked_for?(objective, finished)
  end

  def counts?(_objective, _finished), do: false

  defp asked_for?(%{id: @episodic_and_daily}, finished),
    do: Info.field(finished, :type) != @task or Info.repeat_period(finished) == @daily

  defp asked_for?(_objective, _finished), do: true
end
