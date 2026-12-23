defmodule BezgelorWorld.Spell.ForcedAction do
  @moduledoc """
  The verified rows of ForcedAction (24).

  Nano Skin: Lethal gives attacks from stealth in spell group 333 a guaranteed crit
  (row 146910, client tooltip 562203). Dirty Tricks' Blunder "adds 15% chance to be
  Deflected" to its holder's attacks (row 137183, the tooltip of 57446). Other modes are
  not enabled here.
  """

  alias BezgelorWorld.Spell.Auras

  @certainty 1_065_353_216

  @doc "The rule carried by a supported effect row, or nil."
  def rule(%{
        id: 146_910,
        effectType: 24,
        dataBits00: 1,
        dataBits01: 4_294_967_295,
        dataBits03: @certainty,
        dataBits04: 2,
        dataBits05: 333
      }),
      do: {:lethal_stealth_crit, 333}

  def rule(%{
        id: 137_183,
        effectType: 24,
        dataBits01: 1,
        dataBits03: chance
      }) do
    <<chance::float-32>> = <<chance::unsigned-32>>
    {:attacks_deflected, chance}
  end

  def rule(_effect), do: nil

  @doc "The chance (0.0 to 1.0) that an attack of a unit with `auras` is deflected, on top of its victim's own."
  @spec deflected_chance(map()) :: float()
  def deflected_chance(auras) do
    for({_id, %{forced_action: {:attacks_deflected, chance}}} <- auras, do: chance)
    |> Enum.max(fn -> 0.0 end)
  end

  @doc "Project only ForcedAction auras onto a combat unit."
  def auras(auras),
    do: Map.filter(auras, fn {_id, aura} -> Map.has_key?(aura, :forced_action) end)

  @doc "The spell group empowered by Lethal's live stealth buff."
  def lethal_crit_group(auras, now) do
    Enum.find_value(auras, fn
      {_id, %{forced_action: {:lethal_stealth_crit, group}} = aura} ->
        unless Auras.expired?(aura, now), do: group

      _ ->
        nil
    end)
  end
end
