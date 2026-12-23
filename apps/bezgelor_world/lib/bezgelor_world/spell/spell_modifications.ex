defmodule BezgelorWorld.Spell.SpellModifications do
  @moduledoc """
  ModifySpell (Spell4Effects effectType 55) rows: a lasting effect on the caster that changes
  numbers of other spells while it holds (#2590).

  The numbers live in the client table Spell4Modification, keyed by the 55 row
  (`spell4EffectsId`). Each table row names what it changes (`modificationParameterEnum`), how
  (`modificationTypeEnum`) and by how much (`data00`-`data03`). The client's evaluator for them
  was never found (docs/design/amp-spell-effects.md), so the meaning below is read from build
  16042 tooltips that print the same numbers:

    * Which spells a row changes: `dataBits00` a Spell4Base (every tier), else `dataBits01` a
      spell group (Spell4GroupList). "Decreases the cooldown on your Path action by 17%" (57796:
      group 458, the path abilities); "Suit Power costs are reduced by 2%" (59386: group 327,
      the Stalker abilities that cost Suit Power). Both are shared AMPs that no class wheel shows.
    * Type 0: `old x data00 + data01`. `data03` 1 makes `data02` a floor (0 when unset, so a cast
      time never goes negative); `data03` 0 with a non-zero `data02` makes it a ceiling ("Increases
      the range of Impact and Barrage by 5m": +5, at most 1000). Type 1: `old x data00` (0.98 for
      the 2 % above).
    * Parameters: 0 cast time (ms), 2 range (m), 3 cooldown (ms), 8 innate cost.

  Only the rows in `@rows` are applied; each one sits on an AMP of a class wheel and its tooltip
  prints its numbers. Other rows stay inert as before: the legacy "Lower Cast Time" item rows (13461-13628)
  do not fit the reading above, type 2 (threat, "Running on Empty") is not understood, and the
  ability tier rows are left for their own checks. Nano Field's (188986) and Barrier's (228563)
  rows keep their own handling in `Spell.Vital` and `Spell.Caster`.
  """

  alias BezgelorData.Store

  @effect_modify_spell 55

  # Focus follows its own modifier (UnitProperty2 135, `Spell.Vital`); the cost rows here name a
  # class resource ("Suit Power").
  @focus 15

  # The applied rows, by their 55 Spell4Effects id, with the parameter each is applied for.
  @rows %{
    # Inspirational Charge's Empower 57753 (Esper AMP 443): "The Cast time of Telekinetic Strike
    # and Mind Over Body are reduced by ?s for 5s"; group 609, -250 ms.
    208_792 => 0,
    # Unfair Advantage's stealth buff 60985 (Stalker AMP 865, cast on entering stealth, trigger 217):
    # "Attacks that consume Suit Power when used from Stealth cost ? less Suit Power"; group 327, -8, at least 1.
    148_126 => 8
  }

  @doc "Is `effect` one of the applied ModifySpell rows?"
  @spec handles?(map()) :: boolean()
  def handles?(%{effectType: @effect_modify_spell, id: id}), do: Map.has_key?(@rows, id)
  def handles?(_effect), do: false

  @doc "The applied row ids."
  @spec rows() :: [non_neg_integer()]
  def rows, do: Map.keys(@rows)

  @doc """
  The record an aura keeps for an applied row: its selector (Spell4Base or spell group) and its
  Spell4Modification rows for the parameter it is applied for, by priority.
  """
  @spec from_effect(map()) :: map()
  def from_effect(%{id: id} = effect) do
    param = Map.fetch!(@rows, id)

    %{
      base: Map.get(effect, :dataBits00) || 0,
      group: Map.get(effect, :dataBits01) || 0,
      rows:
        for(
          row <- Store.get_spell4_modifications(id),
          Map.get(row, :modificationParameterEnum, 0) == param,
          Map.get(row, :modificationTypeEnum, 0) in [0, 1],
          do: row
        )
    }
  end

  @doc "The modification records to include in a unit view: the auras built from an applied row."
  @spec auras([map()]) :: [map()]
  def auras(auras), do: for(%{spell_mod: _} = aura <- auras, do: aura)

  @doc """
  `spell4` with its cast time (`:cast_time`), range (`:max_range`) and cooldown (`:cooldown`)
  changed by the rows on `unit` that select it.
  """
  @spec modify_spell(map(), map() | nil) :: map()
  def modify_spell(spell4, unit) do
    case spell_rows(spell4, unit) do
      [] ->
        spell4

      rows ->
        Enum.reduce([cast_time: 0, max_range: 2, cooldown: 3], spell4, fn {field, param}, acc ->
          case Map.get(acc, field) do
            value when is_number(value) -> Map.put(acc, field, fold(value, rows, param, field))
            _ -> acc
          end
        end)
    end
  end

  @doc "Innate `costs` (`[%{vital, amount}]`) of `spell4` changed by the cost rows on `unit`."
  @spec costs([map()], map() | non_neg_integer(), map() | nil) :: [map()]
  def costs(costs, spell4, unit) do
    case spell_rows(spell4, unit) do
      [] ->
        costs

      rows ->
        Enum.map(costs, fn
          %{vital: @focus} = cost -> cost
          %{amount: amount} = cost -> %{cost | amount: fold(amount, rows, 8, :cost)}
        end)
    end
  end

  # The rows of the auras on `unit` that select `spell4`, in the order the auras landed.
  defp spell_rows(spell4, %{spell_mod_auras: [_ | _] = auras}) do
    case spell4_map(spell4) do
      {:ok, spell4} ->
        groups = Store.get_spell4_groups(spell4.id)

        for %{spell_mod: mod} <-
              Enum.sort_by(auras, &{Map.get(&1, :applied_at, 0), Map.get(&1, :effect_unique_id, 0)}),
            selects?(mod, Map.get(spell4, :base_spell_id), groups),
            row <- mod.rows,
            do: row

      _ ->
        []
    end
  end

  defp spell_rows(_spell4, _unit), do: []

  defp spell4_map(%{id: _} = spell4), do: {:ok, spell4}
  defp spell4_map(id) when is_integer(id), do: Store.get(:spells, id)
  defp spell4_map(_spell4), do: :error

  defp selects?(%{base: base}, base_id, _groups) when base > 0, do: base == base_id
  defp selects?(%{group: group}, _base_id, groups) when group > 0, do: group in groups
  defp selects?(_mod, _base_id, _groups), do: false

  # Apply the rows for parameter `param` in order. Cast time and cooldown are whole ms.
  defp fold(value, rows, param, field) do
    result =
      Enum.reduce(rows, value / 1, fn row, acc ->
        if Map.get(row, :modificationParameterEnum, 0) == param, do: modify(acc, row), else: acc
      end)

    if field in [:cast_time, :cooldown], do: round(result), else: result
  end

  @doc """
  One Spell4Modification row on `value`. Type 1: `value x data00`. Type 0: `value x data00 +
  data01`, then the bound (`data03` 1: floor `data02`; 0: ceiling `data02` when set). Never below 0.
  """
  @spec modify(number(), map()) :: float()
  def modify(value, %{modificationTypeEnum: 1} = row), do: max(value * num(row, :data00), 0.0)

  def modify(value, row) do
    result = value * num(row, :data00) + num(row, :data01)
    bound = num(row, :data02)

    cond do
      num(row, :data03) == 1.0 -> max(result, max(bound, 0.0))
      bound != 0.0 -> result |> min(bound) |> max(0.0)
      true -> max(result, 0.0)
    end
  end

  defp num(row, key) do
    case Map.get(row, key) do
      value when is_number(value) -> value / 1
      _ -> 0.0
    end
  end
end
