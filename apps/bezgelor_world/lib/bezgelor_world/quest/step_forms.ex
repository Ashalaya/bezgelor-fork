defmodule BezgelorWorld.Quest.StepForms do
  @moduledoc """
  A quest step done in a form: the spell that shows the bar holding the next step's ability.

  Sylvan Test of Spirit (7023, Celestion): "Speak to Yaenna to be transformed" (the quest text), step 0
  TalkTo Consort Yaenna (QuestObjective 12825, "Ask Yaenna to restore your vind form"), then step 1, cast
  "Vind Tracking Sense" (12879, SpellSuccess on Spell4 36715), then the digs (Spell4 38040 "Q7023 Dig").
  Sense, Dig and Jump Hover (37447) are ActionBarShortcutSet 333, the bar of Spell4 36424 "Q7023 - Spirit
  Vind Disguise" (a Disguise as the Spirit Vind 33217 and an ActionBarSet of 333). Nothing in the client data
  casts 36424: in retail the server's script did, at the talk. Without it the player kept their own look and
  had no Sense or Dig on a bar (reports on GitHub #1075).

  The rule (`rules/0`), read from the tables: a spell with a Disguise effect (0x1F) and an ActionBarSet
  effect (0x17) whose ActionBarShortcutSet holds the spell of a SpellSuccess objective `index` > 0 of a
  quest is that quest's form from step `index` on. The player is put under it (casts it on itself) when the step before is
  complete while the quest is Accepted, and it is taken off when the quest is no longer Accepted (the last
  dig makes it Achieved; an abandon). Over the client data the rule finds Sylvan Test of Spirit's
  36424 only. (Without the Disguise it would also take 36487 "Q6904 Activate Aromatic Explosive", whose bar
  327 holds the spell of step 1 of quest 6903: no form, and tagged for another quest, so not this rule's.) When the form goes is designed (docs/design/designed-values.md, "Quest abilities"):
  retail's "Leave Vind" (38035) is only a RavelSignal to its script.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Abilities, Info, QuestLog}

  @action_bar_set 0x17
  @disguise 0x1F
  # ActionBarShortcutSet button types that name a Spell4.
  @spell_buttons [6, 7, 10]
  @accepted 1

  @type rule :: %{
          quest: non_neg_integer(),
          index: pos_integer(),
          spell4_id: non_neg_integer(),
          set: non_neg_integer()
        }

  @doc "Every form of the rule (see the module doc), built once from the client tables."
  @spec rules() :: [rule()]
  def rules do
    case :persistent_term.get({__MODULE__, :rules}, nil) do
      nil ->
        effects = Store.list(:spell4_effects)
        rules = build(effects)
        # Static data not loaded yet (a test without the Store): don't cache.
        if effects != [], do: :persistent_term.put({__MODULE__, :rules}, rules)
        rules

      rules ->
        rules
    end
  end

  @doc """
  The form spells `log` calls for: those of the rules whose quest is Accepted and whose step before
  the form's is complete.
  """
  @spec wanted(term()) :: MapSet.t(non_neg_integer())
  def wanted(%QuestLog{} = log) do
    for %{quest: quest, index: index, spell4_id: spell} <- rules(),
        QuestLog.quest_state(log, quest) == @accepted,
        QuestLog.objective_complete?(log, quest, index - 1),
        into: MapSet.new(),
        do: spell
  end

  def wanted(_log), do: MapSet.new()

  @doc "The form spells to put on (`add`) and take off (`remove`) when the log changes from `old` to `new`."
  @spec changes(term(), term()) :: {[non_neg_integer()], [non_neg_integer()]}
  def changes(old, new) do
    {before, now} = {wanted(old), wanted(new)}

    {MapSet.to_list(MapSet.difference(now, before)),
     MapSet.to_list(MapSet.difference(before, now))}
  end

  defp build(effects) do
    disguises =
      for e <- effects, Map.get(e, :effectType) == @disguise, into: MapSet.new(), do: e.spellId

    setters =
      for e <- effects,
          Map.get(e, :effectType) == @action_bar_set,
          MapSet.member?(disguises, e.spellId),
          set = Map.get(e, :dataBits00, 0) || 0,
          set > 0,
          uniq: true,
          do: {set, e.spellId}

    by_spell =
      for {set, setter} <- setters,
          button <- 0..11,
          {type, spell} <- [Store.action_bar_shortcut(set, button)],
          type in @spell_buttons and spell > 0 and spell != setter,
          reduce: %{} do
        acc -> Map.update(acc, spell, [{set, setter}], &[{set, setter} | &1])
      end

    for quest <- Store.list(:quests),
        quest_id = Map.get(quest, :id) || Map.get(quest, :ID),
        is_integer(quest_id),
        {:ok, info} <- [Info.get(quest_id)],
        {o, index} <- Enum.with_index(info.objectives),
        index > 0,
        o.type in Abilities.spell_success_types(),
        {set, setter} <- Map.get(by_spell, o.data, []),
        uniq: true,
        do: %{quest: quest_id, index: index, spell4_id: setter, set: set}
  end
end
