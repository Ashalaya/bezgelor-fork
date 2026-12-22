defmodule BezgelorWorld.Spell.SpellModification do
  @moduledoc """
  ModifySpell (Spell4Effects effectType 55): a lasting effect that changes numbers of other
  spells, as the client of build 16042 applies it.

  The row selects its spells by `dataBits00` (a Spell4Base: every Spell4 of it) or, when that is 0,
  `dataBits01` (a spell group: every Spell4 whose Spell4GroupList has it) (0x1405da6b0). What it
  changes is in `Spell4Modification` (`BezgelorData.Store.get_spell4_modifications/1`), rows keyed by
  the effect row: a parameter, a priority, a type and four floats `data00` to `data03`.

  The client keeps the rows of every ModifySpell on the player per selected Spell4, ordered by
  parameter, priority and type (a type 2 last in its priority; 0x1403fcb30), and rebuilds each such
  spell from them (0x1403d4210). For a parameter, starting from the table value (`base`), each
  priority in turn adds the deltas of its rows, all computed against the value the priority starts
  from (`cur`); a type 2 row of that priority bounds their sum. A row's delta (0x1403d6d70):

    * type 0: `x = (data00 - 1) x base + data01`. With `data03` set the row only lowers the value
      and not below `data02`: `max(min(x, 0), min(data02 - cur, 0))`; without it it only raises it
      and not above `data02`: `min(max(x, 0), max(data02 - cur, 0))`.
    * type 1: as type 0 with `x = (data00 - 1) x cur`, the bound `data01` and the flag `data02`.
    * type 2: the bound of its priority's sum: at least `data00` with `data01` set, at most without.
    * type 3: `data00`.

  The parameters read here are the cast time (0, ms), the cooldown (3, ms) and the two innate costs
  (8 and 9: `innateCost0` and `innateCost1`). The tooltips that name a modification (`$(smod=N...)`,
  N the Spell4Modification row) agree: Neutralize's debuff "Suit Power cost increased by
  $(smod=399.mod01rawInt) for each stack" (type 0, +5), the Stalker's Utility AMPs "Suit Power costs
  are reduced by $(smod=419.mod00pctSub)" (type 1, 0.98), the Spellslinger's "Decreases the cooldown
  on your Path action by $(smod=425.mod0pctSub)" (type 0, 0.83 of the base).

  A stacked aura counts once per stack ("for each stack"). Only the rows of `@rows` run, each
  checked against its tooltip; the others stay as they were (`docs/design/designed-values.md`,
  "ModifySpell"). Nano Field's and Barrier's rows keep their own handling (`Spell.Vital`,
  `Spell.Caster`).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{CooldownModifier, Prerequisite}

  @param_cast_time 0
  @param_cooldown 3
  @param_cost0 8
  @param_cost1 9
  @params [@param_cast_time, @param_cooldown, @param_cost0, @param_cost1]

  # The verified rows, by the tooltip that names them.
  @rows [
    # Stalker, Neutralize's debuff (58664): "Suit Power cost increased by $(smod=399.mod01rawInt) for each
    # stack", on spell group 460 (Neutralize and the Stalker's Suit Power attacks).
    140_721,
    # Stalker, Utility AMPs 852 to 854 (59386 to 59388): "Suit Power costs are reduced by
    # $(smod=419.mod00pctSub)" (2, 4 and 6%), on spell group 327.
    148_031,
    148_050,
    148_054,
    # Spellslinger, AMP 277 (57796): "Decreases the cooldown on your Path action by
    # $(smod=425.mod0pctSub)" (17%), on spell group 458.
    148_947,
    # The class tier buffs (Spell.Procs), each named by its icon text: Engineer "$(spell=41341) is now
    # instant" (69557, Bio Shell, group 478, -3000 ms) and "$(spell=41429) is now instant" (70521,
    # Ricochet, group 494, -1250 ms); Esper "$(spell=36821) is now instant" (78231, Pyrokinetic Flame,
    # group 586, -1250 ms); Engineer "Next $(spell=41543) is free." (77119, Mortar Strike, base 25739,
    # -25 Volatility); Esper AMP 57747's Empower, "The Cast Time of Telekinetic Strike and Mind Over Body
    # are reduced by $(spell=57753.lasdata00)s" (57753, group 609, -250 ms).
    174_678,
    179_193,
    205_149,
    200_475,
    208_792
  ]

  @doc "The ModifySpell rows that run here."
  @spec rows() :: [non_neg_integer()]
  def rows, do: @rows

  @doc "Does a ModifySpell row run here?"
  @spec row?(map() | non_neg_integer()) :: boolean()
  def row?(%{id: id}), do: row?(id)
  def row?(id), do: id in @rows

  @doc "The ModifySpell rows of a unit's auras, `{row id, stacks}`, in the order they landed."
  @spec auras([map()]) :: [{non_neg_integer(), pos_integer()}]
  def auras(auras) do
    for %{spell_mod: row} = aura <- Enum.sort_by(auras, &Map.get(&1, :effect_unique_id, 0)),
        do: {row, max(Map.get(aura, :stacks, 1) || 1, 1)}
  end

  @doc """
  A Spell4 as the unit's ModifySpell auras make it: its `cast_time` and `cooldown` (its innate
  costs follow in `Spell.Vital.costs/2`, through `cost/4`).
  """
  @spec apply(map(), map()) :: map()
  def apply(spell4, unit) do
    case for_spell(Map.get(spell4, :id), unit) do
      [] ->
        spell4

      rows ->
        spell4
        |> put_value(:cast_time, value(rows, @param_cast_time, Map.get(spell4, :cast_time) || 0))
        |> put_value(:cooldown, value(rows, @param_cooldown, Map.get(spell4, :cooldown) || 0))
    end
  end

  @doc "The innate cost in `slot` (0 or 1) of a Spell4 after the unit's ModifySpell auras."
  @spec cost(non_neg_integer(), 0 | 1, number(), map()) :: number()
  def cost(spell4_id, slot, amount, unit) do
    case for_spell(spell4_id, unit) do
      [] -> amount
      rows -> value(rows, if(slot == 0, do: @param_cost0, else: @param_cost1), amount)
    end
  end

  defp put_value(spell4, key, value) do
    if Map.has_key?(spell4, key) or value != 0, do: Map.put(spell4, key, value), else: spell4
  end

  # The Spell4Modification rows of the unit's ModifySpell auras that select this Spell4 and still
  # hold (the row's prerequisiteIdCasterPersistence), each once per stack.
  defp for_spell(spell4_id, %{spell_mods: [_ | _] = mods} = unit) when is_integer(spell4_id) do
    for {row_id, stacks} <- mods,
        {:ok, row} <- [Store.get(:spell4_effects, row_id)],
        selects?(row, spell4_id),
        Prerequisite.met?(Map.get(row, :prerequisiteIdCasterPersistence, 0) || 0, unit),
        modification <- Store.get_spell4_modifications(row_id),
        Map.get(modification, :modificationParameterEnum) in @params,
        _ <- 1..stacks,
        do: modification
  end

  defp for_spell(_spell4_id, _unit), do: []

  defp selects?(row, spell4_id) do
    case Map.get(row, :dataBits00, 0) || 0 do
      0 -> CooldownModifier.matches?(2, Map.get(row, :dataBits01, 0) || 0, spell4_id)
      base -> CooldownModifier.matches?(0, base, spell4_id)
    end
  end

  @doc """
  The value of a parameter after the modifications (`rows`, Spell4Modification maps), from `base`
  (0x1403d4210, 0x1403d6d70), rounded to a whole number.
  """
  @spec value([map()], non_neg_integer(), number()) :: integer()
  def value(rows, param, base) do
    rows
    |> Enum.filter(&(Map.get(&1, :modificationParameterEnum) == param))
    |> Enum.group_by(&Map.get(&1, :priority, 0))
    |> Enum.sort_by(fn {priority, _} -> priority end)
    |> Enum.reduce(base * 1.0, fn {_priority, level}, cur ->
      {bounds, others} = Enum.split_with(level, &(Map.get(&1, :modificationTypeEnum) == 2))
      sum = others |> Enum.map(&delta(&1, base * 1.0, cur)) |> Enum.sum()

      sum =
        case bounds do
          [bound | _] -> bound_sum(bound, sum)
          [] -> sum
        end

      cur + sum
    end)
    |> round()
  end

  defp delta(%{modificationTypeEnum: 0} = row, base, cur) do
    x = (f(row, :data00) - 1.0) * base + f(row, :data01)
    limit(x, f(row, :data02) - cur, flag?(row, :data03))
  end

  defp delta(%{modificationTypeEnum: 1} = row, _base, cur) do
    x = (f(row, :data00) - 1.0) * cur
    limit(x, f(row, :data01) - cur, flag?(row, :data02))
  end

  defp delta(%{modificationTypeEnum: 3} = row, _base, _cur), do: f(row, :data00)
  defp delta(_row, _base, _cur), do: 0.0

  # Lowering (`down?`): no rise, and not below the bound; raising: no fall, and not above it.
  defp limit(x, to_bound, true), do: max(min(x, 0.0), min(to_bound, 0.0))
  defp limit(x, to_bound, false), do: min(max(x, 0.0), max(to_bound, 0.0))

  defp bound_sum(row, sum) do
    if flag?(row, :data01), do: max(f(row, :data00), sum), else: min(f(row, :data00), sum)
  end

  defp f(row, key), do: (Map.get(row, key) || 0) * 1.0

  # The client reads these flags as integers (cvttss2si): a value under 1 is unset.
  defp flag?(row, key), do: trunc(f(row, key)) != 0
end
