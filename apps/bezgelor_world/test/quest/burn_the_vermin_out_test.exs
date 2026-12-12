defmodule BezgelorWorld.Quest.BurnTheVerminOutTest do
  @moduledoc """
  Burn the Vermin Out (5360, Whitevale, Sunderstone Hold): reports 409, 737, 1845 ("one of the turret placing locations is
  unclickable, and I can't find 2 of them", "no interaction available to place turrets", "not enough interactable turrets
  to place"). 1 completion; holders at [0, 1, 1, 1, 1] and [2, 1, 1, 1, 1].

  "Place Incendiary Turrets in front of buildings" (7848, count 4, TargetGroup 7608: the Turret Locations Alpha 22696, Bravo
  22697, Charlie 22698, Delta 22699) and four hidden steps (flags 0x8), "Place a turret at Location Alpha / Bravo /
  Charlie / Delta" (7876-7879: ActivateEntity, no data, no TargetGroup, markers WorldLocation2 16413-16416). Each location's
  Creature2 row ties it to its hidden step (questAnimStateId 5360, questAnimObjectiveIndex 1-4) and is shown only while that
  step is open (prerequisiteIdVisibility 7735-7738: IsObjectiveActive(5360, 1-4)).

  The hidden steps were done by walking into their markers (a data-less ActivateEntity with a marker is a place), which hid
  their location unit before it was used: 7848 could no longer reach 4.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5360
  @world 51
  @locations %{7876 => 22_696, 7877 => 22_697, 7878 => 22_698, 7879 => 22_699}
  # WorldLocation2 16413, the marker of the hidden step for Location Alpha.
  @alpha_marker {2331.0, -1001.6, -296.7}

  defp info(objectives),
    do: %{
      character: %{id: nil, level: 23, race: 1, class: 1, faction_id: 166},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])
    }

  defp progress(info),
    do:
      info.quests
      |> QuestLog.active()
      |> Enum.find(&(&1.id == @quest))
      |> Map.fetch!(:objectives)

  defp objective(id) do
    {:ok, q} = Info.get(@quest)
    Enum.find(q.objectives, &(&1.id == id))
  end

  test "a hidden location step is not done by walking into its marker" do
    for {id, _unit} <- @locations,
        do: refute(ObjectiveRules.location_objective?(objective(id)), "#{id}")

    {info, _} = PlayerQuests.moved(info([0, 0, 0, 0, 0]), @world, @alpha_marker)
    assert progress(info) == [0, 0, 0, 0, 0]
  end

  test "using a location's unit counts it for the turrets and does its hidden step" do
    for {id, unit} <- @locations do
      assert ObjectiveRules.matches?(objective(id), {:activate, unit}, []), "#{unit} does #{id}"

      refute ObjectiveRules.matches?(objective(id), {:activate, 22_675}, []),
             "the turret itself does not"
    end

    assert ObjectiveRules.matches?(objective(7848), {:activate, 22_696}, [7608])
  end

  test "in the quest log, using Location Alpha counts one turret and does Alpha's step" do
    {info, _} = PlayerQuests.activated(info([0, 0, 0, 0, 0]), 22_696)
    assert progress(info) == [1, 1, 0, 0, 0]
    {info, _} = PlayerQuests.activated(info, 22_697)
    assert progress(info) == [2, 1, 1, 0, 0]
  end

  test "blast radius: the only such steps in the client data are 5360's four" do
    assert ObjectiveRules.anim_unit_steps() == MapSet.new(Map.keys(@locations))
  end

  describe "controls" do
    test "other data-less ActivateEntity steps with a marker are still places" do
      # The quests whose tied unit no other step names keep the marker (their units have no spawn):
      # Indigenous Mapping 6963 (4932), and 4829's hidden 13809.
      {:ok, q} = Info.get(4932)
      o = Enum.find(q.objectives, &(&1.id == 6963))
      assert ObjectiveRules.location_objective?(o)

      {:ok, q} = Info.get(4829)
      o = Enum.find(q.objectives, &(&1.id == 13_809))
      assert ObjectiveRules.location_objective?(o)
    end

    test "the main step's big marker is not a place: it counts units" do
      refute ObjectiveRules.location_objective?(objective(7848))
    end
  end
end
