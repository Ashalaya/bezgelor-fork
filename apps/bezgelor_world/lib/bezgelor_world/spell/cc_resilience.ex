defmodule BezgelorWorld.Spell.CCResilience do
  @moduledoc """
  How long crowd control lasts on a unit: its CC resilience shortens it, and its CC Duration
  Modifier can lengthen it.

      resilience = the rating curve of GameFormula 1274 on property 64 (Rating CC Resilience),
                   capped at the formula's dataint01 (40 %)
      duration   = clamp(property 165 (CC Duration Modifier, default 1.0) - resilience, 0, 2.0)

  As the client computes it (0x140466000; the 2.0 ceiling is the constant at 0x140b79f58), which
  the Character window shows and `Unit:GetCCDurationModifier` returns. The rating curve is the
  shared one of `DamageCalculator.rating_value/4`. A unit with no resilience and the default
  modifier keeps the full duration; a modifier above 1 (a rune set's debuff, 82732) lengthens it.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.DamageCalculator

  @formula 1274
  @rating_cc_resilience 64
  @cc_duration_modifier 165
  @max_factor 2.0

  @doc "The factor (0..2.0) of a crowd control's duration that `unit` (a Spell.Unit snapshot) suffers."
  @spec duration_factor(map()) :: float()
  def duration_factor(unit) do
    resilience = DamageCalculator.rating_value(@formula, level(unit), property(unit, @rating_cc_resilience), 0.0)
    (property(unit, @cc_duration_modifier) - resilience) |> min(@max_factor) |> max(0.0)
  end

  @doc """
  `aura` with its duration scaled by the holder's factor (an aura with no duration is left as it
  is), or `nil` when nothing of it is left (a factor of 0): the state must not land, since an aura
  with a duration of 0 lasts until removed (`Spell.Auras`). Designed: retail's handling of a
  factor of 0 is not known.
  """
  @spec scale(map(), map()) :: map() | nil
  def scale(%{duration: d} = aura, unit) when is_integer(d) and d > 0 do
    case duration_factor(unit) do
      f when f == 1.0 ->
        aura

      f ->
        case trunc(d * f) do
          0 -> nil
          scaled -> %{aura | duration: scaled}
        end
    end
  end

  def scale(aura, _unit), do: aura

  defp property(unit, id) do
    case unit |> Map.get(:properties, %{}) |> Map.fetch(id) do
      {:ok, value} when is_number(value) -> value / 1
      _ -> Store.unit_property_default(id) / 1
    end
  end

  # A scaled player's effective level (`BezgelorWorld.LevelScaling`), else its level.
  defp level(unit), do: max(Map.get(unit, :combat_level) || Map.get(unit, :level) || 1, 1)
end
