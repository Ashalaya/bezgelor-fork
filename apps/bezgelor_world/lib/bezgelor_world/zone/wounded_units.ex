defmodule BezgelorWorld.Zone.WoundedUnits do
  @moduledoc """
  Units that are there to be healed. A unit whose own activate spell (Creature2
  `spell4IdActivate00-03`) needs its target below a share of its health (Spell4
  `targetBeginInnateRequirement` 1, Health, with eval 8, "below N%") cannot be used at full
  health: the client checks the requirement before it sends ClientActivateUnitCast and shows
  "Target requirements not met" (Spell4CastResult 0x62) itself, so the server never hears of the
  press. A Healing Hand (6575, production report 1008): the medkit 34519 needs each Injured
  Radiant Guard (30616, 30617, 30619, 30621) below 100% health, and the guards stood at full.

  Such a unit spawns, respawns and comes home from an evade at its wounded health, half the
  share the spell names (designed: docs/design/designed-values.md, "Wounded quest units"), and a
  heal never takes it above that: the heal credits the player who cast it (the activation counts
  when the spell executes, `Caster`), and the unit stays usable by the next player. A spawn
  with a captured health (stat 0) keeps it: the Radiant Legionnaires and Messhall Bouncers of
  Illium and Wilderrun whose activate spells carry the same requirement were captured at the full
  health of their kind.

  A second kind stands wounded: a unit a public event objective's text says to heal (Infestation's
  Contaminated Shiphands, "Use medicine to heal $m(creature=23837)"). It spawns at a quarter of its
  maximum health (designed) and comes back that way; a heal restores it as far as its maximum
  (`heal_target_health/3`), and the objective counts the heal
  (`Zone.PublicEvents.creature_healed/6`).
  """

  alias BezgelorData.{PublicEvents, Store}

  # Spell4 targetBeginInnateRequirement: Vital 1 is Health.
  @vital_health 1
  # targetBeginInnateRequirementEval 8: below the value, a percent of the maximum (the Repair Bot's
  # repair needs 100, the Warrior finishers 25).
  @eval_below_percent 8
  # Designed: a wounded unit stands at this share of the threshold (100% -> half health).
  @wounded_share 0.5

  @doc """
  The health a unit of `creature_id` with `max_health` spawns at when it is there to be healed,
  or nil. `spawn_def` is its spawn definition: a captured health (stat 0) wins.
  """
  @spec health(non_neg_integer() | nil, non_neg_integer() | nil, map()) :: pos_integer() | nil
  def health(creature_id, max_health, spawn_def \\ %{})

  def health(creature_id, max_health, spawn_def)
      when is_integer(creature_id) and is_integer(max_health) and max_health > 0 do
    with false <- captured_health?(spawn_def),
         percent when is_number(percent) <- threshold(creature_id) do
      max(trunc(max_health * percent / 100 * @wounded_share), 1)
    else
      _ -> nil
    end
  end

  def health(_creature_id, _max_health, _spawn_def), do: nil

  @doc """
  The health share (percent) a unit of `creature_id` must be below for its own activate spell
  to start, or nil when no activate spell of it asks for one.
  """
  @spec threshold(non_neg_integer()) :: number() | nil
  def threshold(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        Enum.find_value(0..3, fn i ->
          case Map.get(creature, String.to_atom("spell4IdActivate0#{i}")) do
            id when is_integer(id) and id > 0 -> spell_threshold(id)
            _ -> nil
          end
        end)

      _ ->
        nil
    end
  end

  defp spell_threshold(spell4_id) do
    case Store.get_spell4_casting(spell4_id) do
      %{
        targetBeginInnateRequirement: @vital_health,
        targetBeginInnateRequirementEval: @eval_below_percent,
        targetBeginInnateRequirementValue: value
      }
      when is_number(value) and value > 0 and value <= 100 ->
        value

      _ ->
        nil
    end
  end

  defp captured_health?(spawn_def) do
    Enum.any?(Map.get(spawn_def || %{}, :stat_overrides) || [], &match?(%{stat_id: 0}, &1))
  end

  # Designed: a unit a public event objective's text says to heal (Infestation's Contaminated
  # Shiphands, "Use medicine to heal $m(creature=23837)") stands at a quarter of its health, so a
  # heal has something to restore; the first heal that lands counts it for the objective.
  @heal_target_share 0.25

  @doc """
  The health a unit of `creature_id` that a public event objective's text says to heal spawns at: a
  quarter of its maximum (designed), or nil for any other unit. A captured health (stat 0) wins.
  """
  @spec heal_target_health(non_neg_integer() | nil, non_neg_integer() | nil, map()) ::
          pos_integer() | nil
  def heal_target_health(creature_id, max_health, spawn_def \\ %{})

  def heal_target_health(creature_id, max_health, spawn_def)
      when is_integer(creature_id) and is_integer(max_health) and max_health > 0 do
    if captured_health?(spawn_def) or not PublicEvents.heal_target?(creature_id),
      do: nil,
      else: max(trunc(max_health * @heal_target_share), 1)
  end

  def heal_target_health(_creature_id, _max_health, _spawn_def), do: nil

  @doc """
  The health a creature state rests at: its wounded health when it has one, else its maximum. A
  unit a public event objective's text says to heal comes back at its quarter (`heal_target_health/3`).
  """
  @spec rest_health(map()) :: non_neg_integer() | nil
  def rest_health(%{wounded_health: wounded}) when is_integer(wounded), do: wounded
  def rest_health(%{heal_target_health: wounded}) when is_integer(wounded), do: wounded
  def rest_health(%{entity: %{max_health: max}}) when is_integer(max), do: max
  def rest_health(%{template: %{max_health: max}}), do: max
  def rest_health(_), do: nil

  @doc """
  The most a heal can bring a creature state to: its wounded health, else its maximum. (A unit an
  objective's text says to heal is healed to its maximum: the heal is what the objective asks for.)
  """
  @spec heal_cap(map()) :: non_neg_integer() | nil
  def heal_cap(%{wounded_health: wounded, entity: %{health: health}})
      when is_integer(wounded) and is_integer(health),
      do: max(wounded, health)

  def heal_cap(%{entity: %{max_health: max}}), do: max
end
