defmodule BezgelorWorld.Loot.HumanoidMaterialsTest do
  @moduledoc """
  Humanoids drop cloth: the tailoring fiber tiers (Item2Type 211, "Used by the
  Novice Tailor"), Canvas at power level 10 up to Denimite at 50. GitHub #2394:
  a level 1-20 humanoid dropped no Canvas at all, because salvage was its only
  source.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Loot
  alias BezgelorWorld.Loot.{Config, Profile, Roller}

  # Logistics Officer, a level 14 humanoid of Gallow Fields in Algoroc (world 51,
  # 4203 -1044 -4016): the zone of the report.
  @logistics_officer 21_654

  # The fiber tiers: Canvas, Silk, Whimfiber, Rowsdowool, Denimite.
  @canvas 81_827
  @silk 81_836
  @fiber_tiers [81_827, 81_836, 81_845, 81_854, 81_863]

  defp config(overrides \\ %{}) do
    Config.defaults()
    |> Map.merge(overrides)
    |> Map.put(:multipliers, %{credits: 1.0, gear: 1.0, junk: 1.0, materials: 1.0})
  end

  # Every chance passes and every pick takes the first entry, so the material
  # roll is deterministic.
  defp first_roll, do: fn -> 0.0 end

  defp material(profile, cfg \\ config()) do
    profile
    |> Roller.roll(config: cfg, rand: first_roll())
    |> Enum.filter(&(&1.source == :material))
  end

  test "a humanoid is a fiber body" do
    assert %Profile{family: "humanoid", body: "humanoid"} =
             Profile.for_creature(@logistics_officer, 14)

    assert Loot.body_materials("humanoid") == ["fiber"]
  end

  test "the fiber tiers are the tailoring cloth, power levels 10 to 50" do
    assert Enum.map(Loot.material_tiers("fiber"), & &1.id) == @fiber_tiers
    assert Enum.map(Loot.material_tiers("fiber"), & &1.pl) == [10, 20, 30, 40, 50]
  end

  test "a level 14 humanoid drops Canvas, a level 25 one Silk" do
    profile = Profile.for_creature(@logistics_officer, 14)
    assert [%{kind: :item, item_id: @canvas, count: 1, quality: 3}] = material(profile)

    assert [%{item_id: @silk}] = material(%{profile | level: 25})
    # The lowest tier when the level is below all of them (levels 1-9).
    assert [%{item_id: @canvas}] = material(%{profile | level: 1})
  end
end
