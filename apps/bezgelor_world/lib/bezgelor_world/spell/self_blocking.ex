defmodule BezgelorWorld.Spell.SelfBlocking do
  @moduledoc """
  Quest spells whose own endless aura would block their next cast.

  "Squirg Attack!" (Spell4 45285 / 45317, "The Squirg and I" 8811 / 8817) leaves a Fluff aura on its
  caster ("Your Squirg is attacking a member of the opposite faction!") that lasts until removed, and
  its cast prerequisite (18877 / 18889) asks that the caster is not under that aura. The objective
  counts ten of these casts, so something has to end the aura; no client table does, and in retail the
  quest's server script must have. Here it ends with the cast (`Spell.Caster`, after the quest credit),
  whether or not the cast credited anything. The moment is our choice: docs/design/designed-values.md,
  "A quest spell's own endless aura ends with its cast". Without it the client greys the quest action
  out after the first use (GitHub #2224, #1169).

  The rule (`spells/0`), read from the data, takes a Spell4 that:

    * a SpellSuccess objective counts (`Quest.Abilities.spell_success_types/0`);
    * leaves an aura on its caster with no duration (`targetFlags` 1, duration 0, "until removed");
    * is refused to a caster under it: a Prerequisite whose one condition is UnderSpell (15) NotEqual
      this spell. When the casting export carries the spell's own prerequisite
      (`prerequisiteIdCasterCast`), it must be that one; older exports do not carry it.

  Over the client data that is the two spells above and 72895 / 72896 ("The Enemy of My Enemy",
  9596 / 9597), each of which names its prerequisite itself in Spell4.tbl. The other spells with such
  a prerequisite are disguises, toggles and timed buffs no objective counts: their aura is meant to stay.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Spell.AuraEffects

  @under_spell 15
  @not_equal 2
  @target_caster 0x1

  @doc "Does the aura Spell4 `spell4_id` leaves on its caster end with the cast?"
  @spec ends_with_cast?(non_neg_integer()) :: boolean()
  def ends_with_cast?(spell4_id), do: MapSet.member?(spells(), spell4_id)

  @doc "Every spell of the rule, built once from the client tables."
  @spec spells() :: MapSet.t(non_neg_integer())
  def spells do
    case :persistent_term.get({__MODULE__, :spells}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)
        spells = build(objectives)
        # Static data not loaded yet (a test without the Store): don't cache.
        if objectives != [], do: :persistent_term.put({__MODULE__, :spells}, spells)
        spells

      spells ->
        spells
    end
  end

  defp build(objectives) do
    types = Abilities.spell_success_types()

    counted =
      for %{type: type, data: spell} <- objectives, type in types, into: MapSet.new(), do: spell

    for {spell, prerequisites} <- forbidden(),
        MapSet.member?(counted, spell),
        own_prerequisite?(spell, prerequisites),
        Enum.any?(Store.get_spell4_effects(spell), &endless_on_caster?/1),
        into: MapSet.new(),
        do: spell
  end

  # spell => the prerequisites that ask only that the unit is not under it.
  defp forbidden do
    for %{
          prerequisiteTypeId0: @under_spell,
          prerequisiteComparisonId0: @not_equal,
          prerequisiteTypeId1: 0,
          prerequisiteTypeId2: 0,
          value0: spell
        } = row <- Store.list(:prerequisites),
        reduce: %{} do
      acc -> Map.update(acc, spell, [row[:ID] || row[:id]], &[row[:ID] || row[:id] | &1])
    end
  end

  defp own_prerequisite?(spell, prerequisites) do
    case Store.get_spell4_casting(spell) do
      %{prerequisiteIdCasterCast: own} -> own in prerequisites
      _ -> true
    end
  end

  defp endless_on_caster?(effect) do
    (Map.get(effect, :targetFlags, 0) &&& @target_caster) != 0 and
      (Map.get(effect, :durationTime) || 0) == 0 and AuraEffects.lasting?(effect)
  end
end
