defmodule BezgelorWorld.BigBoredBarrelTest do
  @moduledoc """
  GitHub #2082: "a creature next to the Big Bored Barrel stands inside the terrain". The barrel of "I Shall Call
  Her..." (7668, objective 14229, Creature2 38720, no capture) stood on the centre of its marker (WorldLocation2 49372,
  radius 70 m), 4.9 m from a captured Cinderskin Slitherer (37963). Jabbithole's users saw the barrel at five places
  round the Radiant Beta Down, none within 28 m of the centre: it stands at the nearest (`CORRECTED_PLACES`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @barrel 38_720

  test "the barrel stands where it was seen, with no captured unit within 5 m" do
    assert [barrel] = for(s <- DesignedSpawns.for_world(1061), s.creature_id == @barrel, do: s)
    assert barrel.label =~ "Jabbithole"
    assert [x, _y, z] = barrel.position
    assert barrel.position == [3162.0, -973.5, 821.0]

    {:ok, spawns} = BezgelorData.Store.get_creature_spawns(1061)

    # At the marker's centre a task node stood 3.4 m away and a Cinderskin Slitherer 4.9 m; at the sighting the nearest
    # unit is a Ship Debris, 5.7 m away, and the nearest creature a Cinderskin Slitherer, 12.8 m.
    for %{creature_id: id, position: p} <- spawns.creature_spawns do
      {px, _py, pz} = pos(p)
      assert :math.sqrt((px - x) ** 2 + (pz - z) ** 2) > 5.0, "unit #{id} beside the barrel"
    end
  end

  defp pos({x, y, z}), do: {x * 1.0, y * 1.0, z * 1.0}
  defp pos([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}
end
