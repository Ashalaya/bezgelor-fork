defmodule BezgelorWorld.Quest.PowerSurgeTest do
  @moduledoc """
  Power Surge (4842, Algoroc, Annihilator Silo 14): its three steps 6801, 6802 and 6804 are EnterArea
  (22) objectives, "Disrupt <power center> in Annihilator Silo 14 by jumping through its energy core"
  (6801's client text spells it "jumping though"). Each has one map marker of radius 1.0
  (WorldLocation2 14409, 14410, 14411), and the power center it names (Creature2 35250, 35267, 35268)
  spawns 0.2 to 0.3 m from that marker. The general area rule widened the 1 m marker to 15 m, so the
  steps completed as the player walked up to a power center (report 2249). A step that says to move
  through its target is that target's contact volume: the marker's radius plus the pass-through reach.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules}

  @world 51

  # Marker 14409 of 6801 and the spawn of power center alpha (35250) beside it.
  @alpha_marker {4590.155762, -1101.0, -3829.360107}
  @alpha_core {4590.301, -1098.0, -3829.312}

  defp objective(id) do
    {:ok, info} = Info.get(4842)
    Enum.find(info.objectives, &(&1.id == id))
  end

  defp offset({x, y, z}, dx), do: {x + dx, y, z}

  test "the three steps are place steps of the quest" do
    for id <- [6801, 6802, 6804] do
      assert ObjectiveRules.location_objective?(objective(id)), "#{id}"
    end
  end

  test "each step says to move through its target, the misspelt 6801 included" do
    for id <- [6801, 6802, 6804] do
      assert ObjectiveRules.pass_through_text?(id), "#{id}"
    end
  end

  test "walking up to a power center does not disrupt it" do
    o = objective(6801)
    refute ObjectiveRules.at_location?(o, @world, offset(@alpha_marker, 10.0))
    refute ObjectiveRules.at_location?(o, @world, offset(@alpha_marker, 5.0))
  end

  test "jumping through the energy core does" do
    o = objective(6801)
    assert ObjectiveRules.at_location?(o, @world, @alpha_core)
    assert ObjectiveRules.at_location?(o, @world, @alpha_marker)
    assert ObjectiveRules.at_location?(o, @world, offset(@alpha_marker, 2.5))
  end

  test "the other two power centers take the same contact" do
    for {id, {x, y, z}} <- [
          {6802, {4517.820801, -1099.0, -3745.884033}},
          {6804, {4679.064453, -1101.0, -3655.727051}}
        ] do
      o = objective(id)
      assert ObjectiveRules.at_location?(o, @world, {x, y, z}), "#{id}"
      refute ObjectiveRules.at_location?(o, @world, {x + 8.0, y, z}), "#{id}"
    end
  end
end
