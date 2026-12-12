defmodule BezgelorWorld.MasterScribeErnustTest do
  @moduledoc """
  "Too Important to Die" (5361, Whitevale): "Rescue Master Scribe Ernust" (7850, SucceedCSI on Creature2 22734, a 3 s
  interaction with a 1.0 m reach, `activateSpellMaxRange`). Reports 408, 2404 and 2440: "stuck inside the geo of a tank and
  cannot be rescued". The three players stood at the same spot, 0.7 to 0.9 m from Ernust sideways and 4.9 to 5.4 m above
  him (y is the height): (2238.5, -988.3, -313.7), (2238.7, -988.1, -313.6) and (2238.7, -987.8, -314.4). The server
  refuses no use by distance (`Zone.ReachLog` only logs, with a reach of at least 5 m); what stopped the players is the
  client, by distance or by line of sight into the wreck ("Target not in line of sight", report 734). The test holds
  the table's own 1.0 m.

  Ernust was never captured. The designed spawn stood him on the objective's marker, WorldLocation2 42653
  (2239.336, -993.206, -314.121), inside the wreck the players stand on, out of a 1.0 m reach. The generator's correction
  (CORRECTED_PLACES) stands him where the players stood.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @whitevale 51
  @ernust 22_734
  @reporters [
    [2238.5, -988.3, -313.7],
    [2238.7, -988.1, -313.6],
    [2238.7, -987.8, -314.4]
  ]
  # Creature2 22734 activateSpellMaxRange.
  @reach 1.0

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "reports 408, 2404, 2440: Ernust stands within his 1.0 m reach of where the reporting players stood" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@whitevale)
    assert [ernust] = for(d <- defs, d.creature_id == @ernust, do: d)

    for spot <- @reporters do
      assert dist(ernust.position, spot) <= @reach,
             "Ernust at #{inspect(ernust.position)} is #{Float.round(dist(ernust.position, spot), 2)} m " <>
               "from a reporting player at #{inspect(spot)}; the rescue reaches #{@reach} m"
    end
  end
end
