defmodule BezgelorWorld.Spell.ExtricatePullTest do
  @moduledoc """
  GitHub #2618: the Medic's Extricate (Spell4 42241), "Restore ... health and Pull N party members". Its
  ForcedMove row 95667 (kind 9, a target pulled to the caster) hits the telegraph's targets, but
  `Spell.SupportEffects` moved other units only when hostile to the caster, so no ally was pulled.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  @pos {1000.0, 10.0, 1000.0}

  defp position(zone, guid), do: zone_state(zone).entities[guid].position

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  test "Extricate pulls the allies in its telegraph to the Medic" do
    {zone, _world_id} = start_zone()

    medic =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 4, level: 50, report: false)

    ally =
      enter_player(zone, 2,
        position: ahead(@pos, 0.0, 10.0),
        health: 100_000,
        class: 1,
        level: 50,
        report: false
      )

    assert distance(position(zone, ally), @pos) > 9.0

    cast(zone, medic, {:spell4, 42_241}, medic, 1)

    eventually(
      fn -> distance(position(zone, ally), @pos) < 2.0 end,
      3_000,
      "the ally was not pulled in"
    )

    assert position(zone, medic) == @pos
  end
end
