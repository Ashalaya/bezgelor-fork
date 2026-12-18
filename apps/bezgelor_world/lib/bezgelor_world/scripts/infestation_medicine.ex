defmodule BezgelorWorld.Scripts.InfestationMedicine do
  @moduledoc """
  "Administering Medicine" (Spell4 29487, "W1232 Shiphand infestation - Quest Spell"): the medical supplies' ability
  of Infestation, cast from the tracker at a contaminated shiphand (a 2 s heal within 3 m). Each unit it reached is
  passed to the ship's script (`{:signal, :map, :medicine, ...}`), which takes the contamination off a contaminated
  shiphand and counts it for 231 "Heal Contaminated Shiphands" (`Scripts.InfestationShip`).
  """
  use BezgelorWorld.Script, spell: 29_487

  @impl true
  def on_cast(player, _spell, targets, _ctx),
    do: for(unit <- targets, do: {:signal, :map, :medicine, %{player: player, unit: unit}})
end
