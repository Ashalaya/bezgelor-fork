defmodule BezgelorWorld.Quest.KillCredit do
  @moduledoc """
  How much of a "dynamic" kill objective one kill is worth: tougher creatures give more.

  A kill objective with a count above 1 (`BezgelorWorld.Quest.Info.dynamic?/1`) keeps its
  progress in per mille, and the client shows it as a percentage. Retail did not count every
  kill the same: a kill is worth the creature's XpMultiplier (UnitProperty2 131, from its
  Creature2Difficulty, ArcheType and Tier: Fodder 0.2, Minion 0.3, Grunt 0.5, Challenger 1.0,
  Superior 1.75, Prime 3.2, ...), and a Grunt is one of the objective's count:

      XpMultiplier / (0.5 * count)

  of the objective, rounded up to per mille (so that `count` Grunts make exactly 1000).

  Retail evidence, "Indigenous Intelligence" (Quest2 3668, QuestObjective 4791: KillTargetGroups,
  count 5, as in the final client data), as observed by a community tester: a Skeech Scratcher
  (11910, Challenger, 1.0) gives 40%, a Skeech Diviner (11907, Minion, 0.3) 12%. That is
  1.0 / 2.5 and 0.3 / 2.5 exactly. The same quest on an older patch, before "Objective and
  challenge counts have been adjusted for various quests" (patch notes, 2015-02-03), gave 17%
  and 5%: a different count, the same 1.0 : 0.3. "Choppin' Down Stumpkins" (Quest2 4029) in a
  2014 recording (https://youtu.be/a_QvfqBTmHo?t=1308) shows the same ratio again: a Pinewrath
  Barktooth (Minion, 0.3) 22%, a Pinewrath Trunksplitter (Grunt, 0.5) 37%; its scale (100% =
  1.35, not 2.5) is that patch's, not the final one. The cluster weight
  (`clusterContributionValueDifficulty`: Challenger 0.8) does not fit the 40 : 12. Designed value (the scale): docs/design/designed-values.md, Quests,
  "Tougher creatures advance kill objectives more".

  A creature with no XpMultiplier (difficulty 0, critters) counts as before: one kill is
  `1/count`. The switch `config :bezgelor_world, :weighted_kill_credit, false` turns the
  weighting off.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties

  # A Grunt's XpMultiplier: one kill of a Grunt is one of the objective's count.
  @weight_per_count 0.5
  # UnitProperty2 131, XpMultiplier.
  @xp_multiplier 131

  @doc "Is the weighting on (`config :bezgelor_world, :weighted_kill_credit`, default true)?"
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:bezgelor_world, :weighted_kill_credit, true)

  @doc """
  The per mille one kill of `creature_id` adds to the dynamic objective `objective`, or nil
  when the creature has no XpMultiplier (or the weighting is off): the caller then counts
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
  The per mille a kill of XpMultiplier `weight` (> 0) adds to a dynamic objective of `count`:
  `weight / (0.5 * count)`, rounded up (a hair below the next whole number counts as that
  number, for float error), at least 1 and at most 1000.
  """
  @spec weight_permille(number(), pos_integer()) :: pos_integer()
  def weight_permille(weight, count) when weight > 0 and count > 0 do
    (weight * 1000 / (@weight_per_count * count) - 1.0e-6)
    |> Float.ceil()
    |> trunc()
    |> max(1)
    |> min(1000)
  end

  @doc "Kills of XpMultiplier `weight` that complete a dynamic objective of `count`."
  @spec kills_needed(number(), pos_integer()) :: pos_integer()
  def kills_needed(weight, count) do
    permille = weight_permille(weight, count)
    div(1000 + permille - 1, permille)
  end

  @doc "The XpMultiplier (UnitProperty2 131) of `creature_id`; 0.0 if unknown or of difficulty 0."
  @spec weight(non_neg_integer()) :: float()
  def weight(creature_id) do
    # Difficulty 0 has no Creature2Difficulty row: the property would fall back to its plain
    # default (1.0), so such a creature has no weight and counts as `1/count`.
    case Store.get(:creatures, creature_id) do
      {:ok, %{difficulty_id: d}} when is_integer(d) and d > 0 ->
        CreatureProperties.property(creature_id, 1, @xp_multiplier) / 1

      _ ->
        0.0
    end
  end
end
