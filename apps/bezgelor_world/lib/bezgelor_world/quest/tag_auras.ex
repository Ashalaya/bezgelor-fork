defmodule BezgelorWorld.Quest.TagAuras do
  @moduledoc """
  A quest step whose unit hands the player the spell the next step's units ask for.

  The client offers a unit only while its Creature2 `prerequisiteIdAnimState` holds for the player. Two quests
  ask, on the units of a step, for UnderSpell(S) (Prerequisite type 15, equal) together with a condition on the
  quest itself, while nothing in the client data puts the player under S: the units of the step before have only
  the generic activate spell 1817 (an Activate effect). In retail the server's script gave S on that use. Without
  it the next step's units are never offered:

    * Quarantine (5646): "Activate the AI Module Generator to obtain a Scanning AI" (8490, Creature2 24829), then
      "Use the Scanning AI to scan lowborn citizens" (8369, TargetGroup 2641: 24501, 24503, Prerequisite 8325 =
      QuestState(5646) Accepted AND UnderSpell(30972 "Q5646_InfiniteTag")). Reports 1048, 1135, 1137, 1492,
      1493, 1567.
    * Hazmat Training Course (5343): "Put on a Hazmat Suit" (7888, TargetGroup 2340: the suit stands 34645,
      34646), then "Use a Hazmat Suit Recharging Station to recharge your Hazmat Suit" (7890, 22731,
      Prerequisite 18148 = 7572 [QuestState(5343) AND UnderSpell(29564 "q5343 - Dominion Hazmat Suit", a
      DisguiseOutfit)] or 18146). Reports 406, 731, 1842.

  The rule (`givers/0`), read from the data: for objective i+1 of a quest whose units' prerequisite (through
  nested prerequisites) names the quest and UnderSpell(S) equal, each unit of objective i with an activate spell
  that is not S and does not name S in its effects gives S when used by a player holding the quest Accepted
  (`for_activation/2`). Over the client data that is exactly the two quests above. Our reading of the client's
  link, docs/design/designed-values.md, Quests; switch `config :bezgelor_world, quest_tag_auras: false`.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}

  @quest_state 6
  @under_spell 15
  @other_prerequisite 11
  @equal 1
  @accepted 1
  @max_depth 4

  @doc """
  The spells activating `creature_id` puts the player under, given the player's quest log before the use: those
  of the rule (see the module doc) whose quest the log holds Accepted.
  """
  @spec for_activation(non_neg_integer(), term()) :: [non_neg_integer()]
  def for_activation(creature_id, quest_log) do
    if Application.get_env(:bezgelor_world, :quest_tag_auras, true) do
      for {quest_id, spell} <- Map.get(givers(), creature_id, []),
          match?(%QuestLog{}, quest_log),
          QuestLog.quest_state(quest_log, quest_id) == @accepted,
          uniq: true,
          do: spell
    else
      []
    end
  end

  @doc "Every giver of the rule, as creature id => [{quest id, spell}], built once from the client tables."
  @spec givers() :: %{non_neg_integer() => [{non_neg_integer(), non_neg_integer()}]}
  def givers do
    case :persistent_term.get({__MODULE__, :givers}, nil) do
      nil ->
        creatures = Store.list(:creatures_full)
        givers = build(creatures)
        # Static data not loaded yet (a test without the Store): don't cache.
        if creatures != [], do: :persistent_term.put({__MODULE__, :givers}, givers)
        givers

      givers ->
        givers
    end
  end

  defp build(creatures) do
    # {user creature, quest, spell}: a unit whose prerequisite names the quest and asks for UnderSpell(spell).
    asks =
      for c <- creatures,
          id = Map.get(c, :ID) || Map.get(c, :id),
          is_integer(id),
          conditions = conditions(Map.get(c, :prerequisiteIdAnimState, 0), @max_depth),
          quest <- Enum.uniq(for {@quest_state, _cmp, q, _v} <- conditions, q > 0, do: q),
          spell <- Enum.uniq(for {@under_spell, @equal, _o, s} <- conditions, s > 0, do: s),
          do: {id, quest, spell}

    pairs =
      for {quest, rows} <- Enum.group_by(asks, &elem(&1, 1)),
          {:ok, info} <- [Info.get(quest)],
          {[before, step], _} <-
            Enum.with_index(Enum.chunk_every(info.objectives, 2, 1, :discard)),
          step_units = units(step),
          {user, ^quest, spell} <- rows,
          user in step_units,
          giver <- units(before),
          gives?(giver, spell),
          uniq: true,
          do: {giver, {quest, spell}}

    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {giver, list} -> {giver, Enum.uniq(list)} end)
  end

  # A unit with an activate spell that neither is `spell` nor names it in its effects (it would give it itself).
  defp gives?(creature_id, spell) do
    with {:ok, c} <- Store.get_creature_full(creature_id),
         activate when is_integer(activate) and activate > 0 <- Map.get(c, :spell4IdActivate00, 0) do
      activate != spell and
        not Enum.any?(Store.get_spell4_effects(activate), fn e ->
          Enum.any?(0..9, &(Map.get(e, :"dataBits0#{&1}") == spell))
        end)
    else
      _ -> false
    end
  end

  # The units an objective names: `data` when it is a creature, and the creatures of its TargetGroup and of
  # `data` read as a TargetGroup.
  defp units(objective) do
    data = Map.get(objective, :data, 0) || 0
    group = Map.get(objective, :target_group, 0) || 0
    named = if match?({:ok, _}, Store.get_creature_full(data)), do: [data], else: []

    Enum.uniq(
      named ++
        BezgelorData.Paths.target_group_creatures(group) ++
        BezgelorData.Paths.target_group_creatures(data)
    )
  end

  # A prerequisite's conditions {type, comparison, objectId, value}, nested ones (11) flattened.
  defp conditions(_id, 0), do: []

  defp conditions(id, depth) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(0..2, fn i ->
          case Map.get(row, :"prerequisiteTypeId#{i}", 0) do
            type when type in [0, nil] ->
              []

            @other_prerequisite ->
              nested = Map.get(row, :"objectId#{i}", 0)

              conditions(
                if(nested in [0, nil], do: Map.get(row, :"value#{i}", 0), else: nested),
                depth - 1
              )

            type ->
              [
                {type, Map.get(row, :"prerequisiteComparisonId#{i}"),
                 Map.get(row, :"objectId#{i}", 0) || 0, Map.get(row, :"value#{i}", 0) || 0}
              ]
          end
        end)

      :error ->
        []
    end
  end

  defp conditions(_id, _depth), do: []
end
