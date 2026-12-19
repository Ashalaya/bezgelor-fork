defmodule BezgelorWorld.Script.SpellRows do
  @moduledoc """
  What an encounter script needs to know about a spell, read from the client's tables (Spell4,
  Spell4Effects, SpellPhase) instead of written into the script or its data: a cast's length, when in
  it a row runs or a spell is proxied, a throw's distance and flight, the share of the target's maximum
  health a row deals, the interrupt armor and the duration of an aura's rows.

  A script that times its own actions after a cast the pipeline runs (a shield that comes with the
  cast, a hold the cast proxies, a field that lands) reads the time here, so the two cannot drift.
  Every function returns nil when the spell or the row is not in the tables; the caller keeps its
  own fallback.

  The readings are those of the spell pipeline: phases from `Spell.CastMethod.schedule/2` (a
  Multiphase row runs in the phases its phaseFlags name, each phaseDelay after the one before; any
  other spell executes once, at the end of its cast), a row's delayTime after its phase, ForcedMove
  dataBits01 the distance, dataBits03 the time and dataBits06 the arc height (`Spell.SupportEffects`),
  Damage parameterType 7 the target's maximum health (`Spell.DamageCalculator`), UnitPropertyModifier
  property 44 InterruptArmor_Threshold (UnitProperty2), the Difficulty prerequisite (type 143) for
  rows that come in a normal and a veteran pair (`Spell.Prerequisite`).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{CastMethod, Prerequisite}

  @forced_move 3
  @damage 8
  @unit_property_modifier 11
  @proxy 26
  @target_max_health 7
  @interrupt_armor_threshold 44

  @doc "The spell's cast: its cast bar, or the sum of a Multiphase spell's phases (`CastMethod.duration/1`)."
  @spec cast_ms(non_neg_integer()) :: non_neg_integer() | nil
  def cast_ms(spell4_id) do
    case spell(spell4_id) do
      nil -> nil
      spell4 -> CastMethod.duration(spell4)
    end
  end

  @doc """
  The spell's Spell4Effects rows, those of `type` when given, without the rows another difficulty's
  prerequisite gates (`difficulty`: 0 normal, 1 veteran; nil keeps every row).
  """
  @spec rows(non_neg_integer(), integer() | nil, integer() | nil) :: [map()]
  def rows(spell4_id, type \\ nil, difficulty \\ nil) do
    for row <- Store.get_spell4_effects(spell4_id),
        type == nil or Map.get(row, :effectType) == type,
        difficulty == nil or difficulty?(row, difficulty),
        do: row
  end

  @doc "When `row` of the spell runs: ms after the cast begins (the first phase it runs in, plus its delayTime)."
  @spec row_ms(non_neg_integer(), map()) :: non_neg_integer() | nil
  def row_ms(spell4_id, row) do
    with %{} = spell4 <- spell(spell4_id),
         %{at: at} <- Enum.find(steps(spell4), &CastMethod.in_phase?(row, &1.phase)) do
      at + (Map.get(row, :delayTime) || 0)
    else
      _ -> nil
    end
  end

  @doc "When the spell proxies `proxied` (a Proxy row naming it): ms after the cast begins."
  @spec proxy_ms(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def proxy_ms(spell4_id, proxied) do
    case Enum.find(
           rows(spell4_id, @proxy),
           &(proxied in [Map.get(&1, :dataBits00), Map.get(&1, :dataBits01)])
         ) do
      nil -> nil
      row -> row_ms(spell4_id, row)
    end
  end

  @doc "The spell's duration (Spell4 `duration`: how long a field or an aura lasts), or nil."
  @spec duration_ms(non_neg_integer()) :: non_neg_integer() | nil
  def duration_ms(spell4_id) do
    case spell(spell4_id) do
      %{duration: ms} when is_integer(ms) and ms > 0 and ms < 0xFFFF_FFFF -> ms
      _ -> nil
    end
  end

  @doc "How often the spell's periodic Proxy of `proxied` runs (its row's tickTime), or nil."
  @spec tick_ms(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def tick_ms(spell4_id, proxied) do
    case Enum.find(
           rows(spell4_id, @proxy),
           &(proxied in [Map.get(&1, :dataBits00), Map.get(&1, :dataBits01)])
         ) do
      %{tickTime: ms} when is_integer(ms) and ms > 0 -> ms
      _ -> nil
    end
  end

  @doc "The spells the spell's Proxy rows name, in their order."
  @spec proxied(non_neg_integer()) :: [non_neg_integer()]
  def proxied(spell4_id) do
    for row <- rows(spell4_id, @proxy), id = Map.get(row, :dataBits00) || 0, id > 0, do: id
  end

  @doc """
  The throw of the spell's ForcedMove row that runs as the cast begins (`:start`) or as it completes
  (`:finish`): `%{by_m, ms, height_m}`, or nil when no row runs then.
  """
  @spec throw(non_neg_integer(), :start | :finish) :: map() | nil
  def throw(spell4_id, at) do
    with %{} = spell4 <- spell(spell4_id),
         [_ | _] = steps <- steps(spell4),
         step = if(at == :start, do: hd(steps), else: List.last(steps)),
         %{} = row <-
           Enum.find(rows(spell4_id, @forced_move), &CastMethod.in_phase?(&1, step.phase)) do
      %{
        by_m: float(Map.get(row, :dataBits01)),
        ms: Map.get(row, :dataBits03) || 0,
        height_m: float(Map.get(row, :dataBits06))
      }
    else
      _ -> nil
    end
  end

  @doc "The share of the target's maximum health the spell's Damage row deals as the cast completes (parameterType 7), or nil."
  @spec max_health_share(non_neg_integer()) :: float() | nil
  def max_health_share(spell4_id) do
    with %{} = spell4 <- spell(spell4_id),
         [_ | _] = steps <- steps(spell4),
         last = List.last(steps).phase,
         %{} = row <- Enum.find(rows(spell4_id, @damage), &CastMethod.in_phase?(&1, last)),
         {_, share} <- Enum.find(parameters(row), &match?({@target_max_health, _}, &1)) do
      share
    else
      _ -> nil
    end
  end

  @doc "The interrupt armor an aura's rows give (UnitPropertyModifier of property 44) and its row's delay: `%{armor, delay_ms}`."
  @spec interrupt_armor(non_neg_integer()) :: map() | nil
  def interrupt_armor(spell4_id) do
    case Enum.find(
           rows(spell4_id, @unit_property_modifier),
           &(Map.get(&1, :dataBits00) == @interrupt_armor_threshold)
         ) do
      nil ->
        nil

      row ->
        %{armor: trunc(float(Map.get(row, :dataBits03))), delay_ms: Map.get(row, :delayTime) || 0}
    end
  end

  @doc "How long the spell's UnitPropertyModifier rows on its caster last (the immunity a cast gives its caster), or nil."
  @spec caster_modifier_ms(non_neg_integer()) :: non_neg_integer() | nil
  def caster_modifier_ms(spell4_id) do
    case for(
           row <- rows(spell4_id, @unit_property_modifier),
           Map.get(row, :targetFlags) == 1,
           ms = Map.get(row, :durationTime),
           is_integer(ms) and ms > 0,
           do: ms
         ) do
      [] -> nil
      durations -> Enum.max(durations)
    end
  end

  @doc "A row's float column (the raw bits of an IEEE single)."
  @spec float(integer() | nil) :: float()
  def float(nil), do: 0.0

  def float(bits) when is_integer(bits) do
    case <<bits::unsigned-32>> do
      <<value::float-32>> -> value
      _ -> 0.0
    end
  end

  defp spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4
      _ -> nil
    end
  end

  defp steps(spell4), do: CastMethod.schedule(spell4, Map.get(spell4, :cast_time, 0) || 0).steps

  defp parameters(row) do
    for i <- 0..3,
        type = Map.get(row, :"parameterType0#{i}") || 0,
        type != 0,
        do: {type, (Map.get(row, :"parameterValue0#{i}") || 0) / 1}
  end

  # (a row with no prerequisite is for every difficulty; one gated on a Difficulty condition is for its own)
  defp difficulty?(row, difficulty) do
    case Map.get(row, :prerequisiteIdTargetApply) || 0 do
      0 -> true
      id -> Prerequisite.met?(id, %{difficulty: difficulty}) != false
    end
  end
end
