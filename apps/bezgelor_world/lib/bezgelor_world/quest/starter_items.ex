defmodule BezgelorWorld.Quest.StarterItems do
  @moduledoc """
  The starter items a quest's own units ask the player not to hold, once the quest is taken.

  An item that starts a quest (Item2 `quest2IdActivation`) is kept in the bags on accept and
  taken on completion (`Zone.PlayerQuests.accept/5`). A unit of Motherly Love (4975) reads the
  client tables the other way: the Ravenok Eggs (19277) are offered (Creature2
  `prerequisiteIdAnimState` 7341) only while the player does **not** hold item 12662
  (ItemOnCharacter, Prerequisite type 14, not equal), and while 4975 is untaken or its first
  step is active, and the player is an Exile. The client decides by itself whether it offers a
  unit, so with the item kept the eggs were neither highlighted nor usable and the quest could
  not be done (reports 2152, 2243, 2311, 2333).

  The rule (`by_quest/0`) is read from the data, not listed. An item counts when its Item2
  starts a quest and a creature's gate (AnimState, Visibility or ActivateSpell prerequisite,
  nested ones followed) can be met **with that quest Accepted and the item absent**. The gate
  is evaluated for that state (`met?/3`): QuestState of the quest reads Accepted, its
  IsObjectiveActive conditions hold, the item is not held, any other condition is assumed
  met. Over the client data that is Motherly Love only. The other gates that name a starter
  item do not qualify:

    * Warning Signs (6658, unit 31162, item 17391), Forgotten History (6798, 31259, item
      17620), Boon of Hydris (6785, 31341, item 17404) and The Mask of Life (7987, 39756, item
      21452) also require the quest to be untaken (QuestState equal 0), so taking the item on
      accept would help nothing;
    * 7987's units 50286 and 50287 are shown only while item 21452 is held (Prerequisite
      20595), so taking it would hide them.

  The item is then used up when the quest is accepted (`QuestLog.add/2`), given back when the
  quest is abandoned (`QuestLog.abandon/2`, by mail when the bags are full), so it can be
  started again, and taken from a player who holds it with the quest already taken
  (`Zone.PlayerQuests.items_changed/2`). Our reading, docs/design/designed-values.md, Quests
  ("A starter item the quest's units ask the player not to hold").
  """

  alias BezgelorData.Store

  @item_on_character 14
  @quest_state 6
  @other_prerequisite 11
  @equal 1
  @not_equal 2
  @accepted 1
  @max_depth 4
  @fields [
    :prerequisiteIdAnimState,
    :prerequisiteIdVisibility,
    :prerequisiteIdActivateSpell00,
    :prerequisiteIdActivateSpell01,
    :prerequisiteIdActivateSpell02,
    :prerequisiteIdActivateSpell03
  ]

  @doc "The items taken when `quest_id` is accepted: `[]` when none."
  @spec items(non_neg_integer()) :: [non_neg_integer()]
  def items(quest_id) do
    Map.get(by_quest(), quest_id, [])
  end

  @doc """
  Every quest with such items, as quest id => [item id], built once from the client tables.
  """
  @spec by_quest() :: %{non_neg_integer() => [non_neg_integer()]}
  def by_quest do
    case :persistent_term.get({__MODULE__, :by_quest}, nil) do
      nil ->
        creatures = Store.list(:creatures_full)
        built = build(creatures)
        # Static data not loaded yet (a test without the Store): don't cache.
        if creatures != [], do: :persistent_term.put({__MODULE__, :by_quest}, built)
        built

      built ->
        built
    end
  end

  defp build(creatures) do
    for c <- creatures,
        field <- @fields,
        id = Map.get(c, field, 0),
        is_integer(id) and id > 0,
        item <- not_held(id, @max_depth),
        quest = Store.item_quest_activation(item),
        quest > 0,
        met?(id, quest, item),
        reduce: %{} do
      acc -> Map.update(acc, quest, [item], &Enum.sort(Enum.uniq([item | &1])))
    end
  end

  # The items a prerequisite (nested ones followed) asks the player not to hold.
  defp not_held(_id, 0), do: []

  defp not_held(id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(conditions(row), fn
          {@item_on_character, @not_equal, _object, value} -> [value]
          {@other_prerequisite, _cmp, object, value} -> not_held(nested(object, value), depth - 1)
          _ -> []
        end)

      :error ->
        []
    end
  end

  @doc """
  Can the prerequisite `id` be met with `quest` Accepted and `item` absent? (Other
  conditions are assumed met.)
  """
  @spec met?(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: boolean()
  def met?(id, quest, item), do: met?(id, quest, item, @max_depth)

  defp met?(_id, _quest, _item, 0), do: true

  defp met?(id, quest, item, depth) do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        results = Enum.map(conditions(row), &condition(&1, quest, item, depth))

        # The client reads bit 0 of flags: clear AND, set OR.
        if Bitwise.band(Map.get(row, :flags, 0), 1) == 1,
          do: Enum.any?(results),
          else: Enum.all?(results)

      :error ->
        true
    end
  end

  defp condition({@item_on_character, cmp, _object, item}, _quest, item, _depth),
    do: cmp == @not_equal

  defp condition({@quest_state, cmp, quest, value}, quest, _item, _depth) when cmp in [1, 2],
    do: if(cmp == @equal, do: @accepted == value, else: @accepted != value)

  defp condition({@other_prerequisite, cmp, object, value}, quest, item, depth) do
    nested = met?(nested(object, value), quest, item, depth - 1)
    if cmp == @not_equal, do: not nested, else: nested
  end

  defp condition(_condition, _quest, _item, _depth), do: true

  defp nested(object, value), do: if(object in [0, nil], do: value, else: object)

  # A prerequisite row's conditions as {type, comparison, objectId, value}.
  defp conditions(row) do
    for i <- 0..2, type = Map.get(row, :"prerequisiteTypeId#{i}", 0), type not in [0, nil] do
      {type, Map.get(row, :"prerequisiteComparisonId#{i}"), Map.get(row, :"objectId#{i}", 0) || 0,
       Map.get(row, :"value#{i}", 0) || 0}
    end
  end
end
