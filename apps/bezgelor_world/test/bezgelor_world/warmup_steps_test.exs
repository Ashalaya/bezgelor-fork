defmodule BezgelorWorld.WarmupStepsTest do
  @moduledoc """
  The tables the first use of a unit reads are steps of `BezgelorWorld.Warmup`. `BezgelorWorld.WarmupTest` proves
  what the steps build, but needs the client tables; this holds the list where they are absent, so a step that
  is dropped is noticed there too.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Quest.{Communicator, Relations, ScanSteps, StarterItems, TagAuras}
  alias BezgelorWorld.Path.SettlerStructures
  alias BezgelorWorld.Quest.StepForms
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Warmup

  test "the first use of a unit finds its tables built at start-up" do
    assert {:scan_steps, &ScanSteps.all/0} in Warmup.steps()
    assert {:tag_auras, &TagAuras.givers/0} in Warmup.steps()
  end

  test "the first bag change and the first communicator call find their tables built at start-up" do
    assert {:starter_items, &StarterItems.by_quest/0} in Warmup.steps()
    assert {:communicator, &Communicator.warm/0} in Warmup.steps()
  end

  test "the first accept of a faction group kill quest finds its table built at start-up" do
    assert {:faction_group_creatures, &Relations.warm_faction_groups/0} in Warmup.steps()
  end

  test "the first timed control effect of a player on themselves finds its table built at start-up" do
    assert {:activate_spells, &AuraEffects.warm/0} in Warmup.steps()
  end

  test "the first depot a player builds on finds the settler structure tables built at start-up" do
    assert {:settler_structures, &SettlerStructures.warm/0} in Warmup.steps()
  end

  test "the first quest log change finds the step forms built at start-up" do
    assert {:step_forms, &StepForms.rules/0} in Warmup.steps()
  end

  test "the activate spells and the step forms come before every other step" do
    assert [:activate_spells, :step_forms | _] = Enum.map(Warmup.steps(), &elem(&1, 0))
  end
end
