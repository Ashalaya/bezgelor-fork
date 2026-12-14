defmodule BezgelorWorld.RedmoonFusesTest do
  @moduledoc """
  GitHub #2077 (report 2651): in "Redmoon's Ruin" (5577, objective 8222, 6 of the 10 Fuses), some Fuses stood "inside
  terrain pieces" of the Redmoon Dockyard. The rule had stood the ten (no capture) on rings 3 to 12 m round the centres
  of the objective's four markers (WorldLocation2 17781-17784, radius 73 to 108 m). They stand where Jabbithole's users
  saw Fuses (14 places, its creature 769), 0.5 m under the stored height (`CORRECTED_PLACES`, provenance reference).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @fuses [24_284, 24_389, 24_390, 24_391, 24_392, 24_393, 24_394, 24_395, 24_396, 24_397]
  @sightings [
    {3573, -941, -357},
    {3611, -937, -297},
    {3629, -936, -330},
    {3673, -938, -253},
    {3686, -938, -309},
    {3692, -927, -389},
    {3791, -935, -328},
    {3806, -940, -228},
    {3813, -929, -394},
    {3833, -939, -276},
    {3888, -939, -293},
    {3889, -937, -174},
    {3925, -941, -234},
    {3938, -942, -283}
  ]

  defp entries do
    path = Application.app_dir(:bezgelor_data, "priv/data/designed_spawns.json")
    for e <- path |> File.read!() |> Jason.decode!() |> Map.fetch!("spawns"), e["quest_id"] == 5577, do: e
  end

  test "each of the ten Fuses stands at a place of its own where a Fuse was seen, as reference" do
    entries = entries()
    assert Enum.sort(for e <- entries, do: e["creature_id"]) == @fuses

    places =
      for e <- entries do
        [x, y, z] = e["position"]
        assert e["provenance"] == "reference", "Fuse #{e["creature_id"]}"
        assert e["basis"] =~ "Jabbithole"

        assert Enum.find(@sightings, fn {sx, sy, sz} ->
                 abs(x - sx) < 0.01 and abs(z - sz) < 0.01 and abs(y - (sy - 0.5)) < 0.01
               end),
               "Fuse #{e["creature_id"]} at #{inspect(e["position"])}"

        {x, z}
      end

    assert length(Enum.uniq(places)) == 10
  end

  test "the zone spawns the ten Fuses at those places" do
    fuses = for s <- DesignedSpawns.for_world(51), s.creature_id in @fuses, do: s
    assert length(fuses) == 10
    assert Enum.all?(fuses, &(&1.label =~ "corrected by hand"))
  end
end
