defmodule BezgelorWorld.Quest.UrgentRescueCaptivesTest do
  @moduledoc """
  "Urgent Rescue" (4509, Galeras, GitHub #2138), QuestObjective 6150: "Rescue the captive XAS Researchers being
  harassed by Thundercall Pell", ActivateEntity, `data` 1572 (a group of the Thundercall Pell: 1570 and 1571),
  reward-pane TargetGroup 8699 (the XAS Researchers 16605-16608, Friendly To All, no activate spell). A player
  could attack the researchers and their deaths counted: the rescue is done by killing the Pell.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{ObjectiveRules, Relations}

  @objective %{id: 6150, type: 5, data: 1572, target_group: 8699, count: 6, flags: 4}
  @researchers [16_605, 16_606, 16_607, 16_608]
  # Thundercall Wind-Witch, Wind-Speaker and Warrior (Q4509).
  @pell [16_611, 16_612, 16_613]
  @exile 167

  test "killing a researcher does not count; killing a Pell does" do
    for r <- @researchers,
        do: refute(ObjectiveRules.matches?(@objective, {:kill, r}, Relations.target_groups(r)), "#{r} counted")

    for p <- @pell,
        do: assert(ObjectiveRules.matches?(@objective, {:kill, p}, Relations.target_groups(p)), "#{p} did not count")
  end

  test "the researchers are no kill targets, so an Exile cannot hurt them" do
    for r <- @researchers do
      refute Faction.kill_target?(r)
      refute Faction.units_hostile?(%{type: :player, faction: @exile}, %{type: :creature, faction: 219, creature_id: r})
    end
  end
end
