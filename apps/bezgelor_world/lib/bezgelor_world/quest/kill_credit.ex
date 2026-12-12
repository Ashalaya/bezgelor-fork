defmodule BezgelorWorld.Quest.KillCredit do
  @moduledoc """
  How much of a "dynamic" kill objective one kill is worth: tougher creatures give more.

  A kill objective with a count above 1 (`BezgelorWorld.Quest.Info.dynamic?/1`) keeps its
  progress in per mille, and the client shows it as a percentage ("Quest: Kill Pinewrath
  Stumpkins (22%)"). Retail did not count every kill the same. In "Choppin' Down Stumpkins"
  (Quest2 4029, QuestObjective 5287: KillTargetGroups, count 5) a retail recording shows
  22% -> 59% -> 81% -> Completed (https://youtu.be/a_QvfqBTmHo?t=1308): a Pinewrath
  Barktooth gives 22%, a Pinewrath Trunksplitter 37%.

  The client tables give the weight: `Creature2Difficulty.clusterContributionValueDifficulty`
  of the creature's difficulty (Barktooth 20931: difficulty 2 = 0.3, Trunksplitter 20932:
  difficulty 3 = 0.5; 0.3 : 0.5 is the 22 : 37 of the recording). A kill is worth

      weight / (0.27 * count)

  of the objective, rounded to per mille: 222 and 370 for the Stumpkins. The factor 0.27 is
  fitted to that one recording (0.3 / 1.35 = 22.2%, 0.5 / 1.35 = 37.0%, three kills 81.5%).
  Designed value, docs/design/designed-values.md, Quests, "Tougher creatures advance kill
  objectives more".

  A creature without a difficulty weight counts as before: one kill is `1/count`. The switch
  `config :bezgelor_world, :weighted_kill_credit, false` turns the weighting off.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Loot.Profile

  # 1.35 / 5: the weight that is 100% of a count-5 objective in the retail recording.
  @weight_per_count 0.27

  @doc "Is the weighting on (`config :bezgelor_world, :weighted_kill_credit`, default true)?"
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:bezgelor_world, :weighted_kill_credit, true)

  @doc """
  The per mille one kill of `creature_id` adds to the dynamic objective `objective`, or nil
  when the creature has no difficulty weight (or the weighting is off): the caller then counts
  the kill as `1/count`. Always at least 1, at most 1000.
  """
  @spec permille(map(), non_neg_integer()) :: pos_integer() | nil
  def permille(%{count: count}, creature_id) when is_integer(count) and count > 1 do
    with true <- enabled?(),
         weight when weight > 0 <- weight(creature_id) do
      weight_permille(weight, count)
    else
      _ -> nil
    end
  end

  def permille(_objective, _creature_id), do: nil

  @doc """
  The per mille a kill of difficulty weight `weight` (> 0) adds to a dynamic objective of `count`:
  `weight / (0.27 * count)`, rounded, at least 1 and at most 1000.
  """
  @spec weight_permille(number(), pos_integer()) :: pos_integer()
  def weight_permille(weight, count) when weight > 0 and count > 0 do
    (weight * 1000 / (@weight_per_count * count))
    |> round()
    |> max(1)
    |> min(1000)
  end

  @doc "Kills of difficulty weight `weight` that complete a dynamic objective of `count`."
  @spec kills_needed(number(), pos_integer()) :: pos_integer()
  def kills_needed(weight, count) do
    permille = weight_permille(weight, count)
    div(1000 + permille - 1, permille)
  end

  @doc "The Creature2Difficulty weight (clusterContributionValueDifficulty) of `creature_id`, 0.0 if none."
  @spec weight(non_neg_integer()) :: float()
  def weight(creature_id) do
    case Store.get(:creatures, creature_id) do
      {:ok, creature} -> Profile.weight(Map.get(creature, :difficulty_id) || 0)
      _ -> 0.0
    end
  end
end
