defmodule BezgelorWorld.Quest.InertStepsListedTest do
  @moduledoc """
  Reports 1059, 1457 (Taken Away 4508, "Check on Research Assistant Jayna", 6159) and 934, 1836 (Trial of
  Courage 6339, "Listen to Varonia Cazalon", 9737 and 14639): ActivateEntity steps on units the client offers
  nothing on, above level 15, where the inert-step rule (coming up to the unit counts) is not applied. The
  listed steps are an exception. Training the XAS (4621, "demonstrate weapon skills", count
  5) is left out of the list.

  Quest 5263 "The Emissary" (Exile, level 23): "Meet with Avra Darkos" (QuestObjective 7655, TargetGroup 7593 =
  Avra Darkos 21678, no activate spell, gossip or quest link, faction 171, Beloved to the Exile, 167 -> 171 level
  10). Its step is an ActivateEntity on a unit the client offers nothing on, above level 15, the shape the
  listed exception covers; players stop at this step and no report has been filed.
  (Its activation prompt text, 185728, is a blank string: `prompt?/1` still counts it as a prompt, so the unit is
  not an `inert_step?/1` by the rule; it is listed the way the other three are.)
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.ObjectiveRules

  @jayna 16_595
  @cazalon 28_198

  test "coming up to Jayna and to Cazalon counts" do
    assert ObjectiveRules.approach_unit?(@jayna)
    assert ObjectiveRules.approach_unit?(@cazalon)
    assert is_float(ObjectiveRules.approach_radius(@jayna))
    assert is_float(ObjectiveRules.approach_radius(@cazalon))
  end

  test "other units of the same shape above level 15 are still not approach units" do
    # the XAS Researchers of Training the XAS 4621 (count 5) and the Truthbound Sentinel of 4508's west breach
    refute ObjectiveRules.approach_unit?(16_950)
    refute ObjectiveRules.approach_unit?(23_519)
  end

  @avra 21_678

  test "coming up to Avra Darkos counts (\"Meet with Avra Darkos\", 5263)" do
    assert ObjectiveRules.approach_unit?(@avra)
    assert is_float(ObjectiveRules.approach_radius(@avra))
  end
end
