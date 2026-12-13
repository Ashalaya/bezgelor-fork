defmodule BezgelorWorld.FirebombTheForgesTest do
  @moduledoc """
  "Firebomb the Forges" (7911, Wilderrun), objective 14310: "Plant Timed Explosives on $m(creature=38061) in Kel
  Ulgar" (count 4). The units to use are Creature2 38957 "Plant Timed Explosive" (TargetGroup 4876; its description
  calls it an invisible medium box, activate spell 41157 "Planting Timed Explosive", reach 5 m), which no capture saw.
  The designed spawns stood them on the centres of the objective's three map markers (WorldLocation2 44911-44913, 150
  to 160 m wide) at the markers' heights: in Kel Ulgar's multi-level fortress the one the players went to was 6.6 m
  above the floor of report 2012 and 23.7 m above that of report 2510, out of reach.

  The text puts the explosives on the Kel Ulgar Forges (38061, "Q7911 - Firebomb the Forges" in its description),
  whose captured spawns stand on the floors the fortress has. Each forge inside the objective's markers has a
  Plant Timed Explosive beside it, at the forge's own height.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns

  @world 22
  @quest 7911
  @explosive 38_957
  @forge 38_061
  # WorldLocation2 44911, 44912, 44913 (QuestObjective 14310 worldLocationsIdIndicator00-02): {centre, radius}.
  @markers [
    {{3364.253418, -665.513428, -4160.694336}, 159.872849},
    {{3288.231934, -802.585938, -3925.883545}, 150.0},
    {{3283.371094, -802.585938, -4390.494141}, 150.0}
  ]
  # Beside the forge: within the client's 5 m reach of a player standing at the forge.
  @beside 3.0
  @same_floor 0.5

  defp explosives do
    for s <- DesignedSpawns.for_world(@world),
        s.creature_id == @explosive,
        s.quest_id == @quest,
        do: Enum.map(s.position, &(&1 * 1.0))
  end

  defp forges do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)

    for s <- spawns,
        s.creature_id == @forge,
        do: Enum.map(s.position, &(&1 * 1.0))
  end

  defp in_markers?([x, y, z]) do
    Enum.any?(@markers, fn {{mx, my, mz}, r} -> dist([x, y, z], [mx, my, mz]) <= r end)
  end

  defp beside?([_, y, _] = e, [_, fy, _] = f),
    do: dist(e, f) <= @beside and abs(y - fy) <= @same_floor

  defp dist([a, b, c], [d, e, f]),
    do: :math.sqrt((a - d) * (a - d) + (b - e) * (b - e) + (c - f) * (c - f))

  test "every Plant Timed Explosive stands beside a captured Kel Ulgar Forge, on its floor" do
    units = explosives()
    assert length(units) >= 4, "objective 14310 needs 4; #{length(units)} placed"
    all_forges = forges()

    away =
      Enum.reject(units, fn e -> Enum.any?(all_forges, &beside?(e, &1)) end)

    assert away == [], "Plant Timed Explosives beside no forge: #{inspect(away)}"
  end

  test "every Kel Ulgar Forge inside the objective's markers has a Plant Timed Explosive beside it" do
    units = explosives()
    inside = Enum.filter(forges(), &in_markers?/1)
    assert inside != []

    bare = Enum.reject(inside, fn f -> Enum.any?(units, &beside?(&1, f)) end)
    assert bare == [], "forges with no explosive beside them: #{inspect(bare)}"
  end
end
