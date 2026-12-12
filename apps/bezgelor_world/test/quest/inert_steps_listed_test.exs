defmodule BezgelorWorld.Quest.InertStepsListedTest do
  @moduledoc """
  Reports 1059, 1457 (Taken Away 4508, "Check on Research Assistant Jayna", 6159) and 934, 1836 (Trial of
  Courage 6339, "Listen to Varonia Cazalon", 9737 and 14639): ActivateEntity steps on units the client offers
  nothing on, above level 15, where the inert-step rule (coming up to the unit counts) is not applied. The
  three steps are a listed exception, behind `config :bezgelor_world, inert_steps_listed: true` (off by default:
  the owner's call, v116 `backlog-b4-notes.md`). Training the XAS (4621, "demonstrate weapon skills", count
  5) is left out of the list.

  Quest 5263 "The Emissary" (Exile, level 23): "Meet with Avra Darkos" (QuestObjective 7655, TargetGroup 7593 =
  Avra Darkos 21678, no activate spell, gossip or quest link, faction 171, Beloved to the Exile, 167 -> 171 level
  10). Its step is an ActivateEntity on a unit the client offers nothing on, above level 15, the shape the
  listed exception covers; 10 characters on production stopped at objective index 3 with no report filed.
  (Its activation prompt text, 185728, is a blank string: `prompt?/1` still counts it as a prompt, so the unit is
  not an `inert_step?/1` by the rule; it is listed the way the other three are.)
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.ObjectiveRules

  @jayna 16_595
  @cazalon 28_198

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_world, :inert_steps_listed) end)
  end

  test "off by default: the units of the three steps are not approach units" do
    refute ObjectiveRules.approach_unit?(@jayna)
    refute ObjectiveRules.approach_unit?(@cazalon)
    assert ObjectiveRules.approach_radius(@jayna) == nil
  end

  test "with the switch on, coming up to Jayna and to Cazalon counts" do
    Application.put_env(:bezgelor_world, :inert_steps_listed, true)
    assert ObjectiveRules.approach_unit?(@jayna)
    assert ObjectiveRules.approach_unit?(@cazalon)
    assert is_float(ObjectiveRules.approach_radius(@jayna))
    assert is_float(ObjectiveRules.approach_radius(@cazalon))
  end

  test "with the switch on, other units of the same shape above level 15 are still not approach units" do
    Application.put_env(:bezgelor_world, :inert_steps_listed, true)
    # the XAS Researchers of Training the XAS 4621 (count 5) and the Truthbound Sentinel of 4508's west breach
    refute ObjectiveRules.approach_unit?(16_950)
    refute ObjectiveRules.approach_unit?(23_519)
  end

  @avra 21_678

  test "off by default: Avra Darkos is not an approach unit" do
    refute ObjectiveRules.approach_unit?(@avra)
    assert ObjectiveRules.approach_radius(@avra) == nil
  end

  test "with the switch on, coming up to Avra Darkos counts (\"Meet with Avra Darkos\", 5263)" do
    Application.put_env(:bezgelor_world, :inert_steps_listed, true)
    assert ObjectiveRules.approach_unit?(@avra)
    assert is_float(ObjectiveRules.approach_radius(@avra))
  end
end
