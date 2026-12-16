defmodule BezgelorWorld.Zone.FirebombTheForgesTest do
  @moduledoc """
  "Firebomb the Forges" (7911), objective 14310: activate 4 "Plant Timed Explosive" units (38957, target
  group 4876; activate spell 41157, 2 s, range 5 m) at the Kel Ulgar Forges (38061) in Wilderrun. The
  designed explosive units stand at the centres of the objective's 150 m marker areas (WorldLocation2
  44911-44913), 25 to 160 m from any forge, so a player at a forge finds nothing to click (player report
  666).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store

  @world 22
  @forge 38_061
  @explosive 38_957
  # Creature2 38957 activateSpellMaxRange.
  @range 5.0

  defp pos(%{position: {x, y, z}}), do: {x, y, z}
  defp pos(%{position: [x, y, z]}), do: {x, y, z}

  defp dist({a, b, c}, {d, e, f}), do: :math.sqrt((a - d) ** 2 + (b - e) ** 2 + (c - f) ** 2)

  test "four forges each have an explosive unit in activate range" do
    forges = Store.get_spawns_for_creature(@forge) |> Enum.map(&pos/1)
    # The explosives are designed units (`designed_spawns.json`), not captured ones.
    explosives =
      BezgelorWorld.DesignedSpawns.for_world(@world)
      |> Enum.filter(&(&1.creature_id == @explosive))
      |> Enum.map(&pos/1)

    assert forges != []

    armed =
      Enum.count(forges, fn f -> Enum.any?(explosives, &(dist(f, &1) <= @range)) end)

    assert armed >= 4,
           "#{armed} of #{length(forges)} forges have a Plant Timed Explosive unit within #{@range} m"
  end
end
