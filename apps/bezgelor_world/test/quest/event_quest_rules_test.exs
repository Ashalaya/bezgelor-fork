defmodule BezgelorWorld.Quest.EventQuestRulesTest do
  @moduledoc """
  Which CompleteEvent objectives the server stands in for with their map marker (#343): an event the server does not
  run, or a defined event whose entry level is above the quest's own ("a quest never waits for content its level
  cannot enter"), or an instance's event in a world that is none of the quest's (#2020). A quest at or above an
  open-world event's level waits for the event.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}

  defp event_objective(quest_id, event_id) do
    {:ok, info} = Info.get(quest_id)

    Enum.find(info.objectives, &(&1.type == 25 and &1.data == event_id)) ||
      flunk("quest #{quest_id} names no event #{event_id}")
  end

  describe "stood in by the marker" do
    # ("A Vigilant Defense", 6648, event 293, is a quest holdout now: `BezgelorWorld.Scripts.QuestHoldouts`)
    test "the Dominion levelling quests of #343 that still use the marker" do
      for {quest, event} <- [{6606, 289}, {6890, 313}, {6589, 285}] do
        o = event_objective(quest, event)
        assert o.locations != [], "quest #{quest}: a marker"

        assert ObjectiveRules.event_stand_in?(o),
               "quest #{quest}: event #{event} is stood in for by the marker"

        assert ObjectiveRules.location_objective?(o)
        refute ObjectiveRules.paired_event?(o)
      end
    end

    # Buzzbing Onslaught (5980, event 209, an arena's) and Hold the Line (4694, event 111, Crimelords of
    # Whitevale's) are no longer ones: their steps are run by `BezgelorWorld.Scripts.BuzzbingOnslaught`
    # (PR #2197) and `BezgelorWorld.Scripts.HoldTheLine`, so the marker does not stand in for them.
    test "other quests that name a step of an adventure, a dungeon or an arena above their level" do
      for {quest, event} <- [{6271, 234}, {6706, 300}, {5724, 173}] do
        assert ObjectiveRules.event_stand_in?(event_objective(quest, event)),
               "quest #{quest}, event #{event}"
      end
    end

    # The numbers are holdouts' and only happen to be open-world events of other worlds too.
    test "an open-world event of another world: Breaking and Entering, Here They Come, Bubble Blockade, Overlord - Delta" do
      for {quest, event} <- [{5078, 100}, {5655, 163}, {8889, 548}, {9487, 593}] do
        assert BezgelorWorld.PublicEvent.Definitions.get(event).id == event
        o = event_objective(quest, event)
        assert ObjectiveRules.event_stand_in?(o), "quest #{quest}, event #{event}"
        assert ObjectiveRules.location_objective?(o)
        refute ObjectiveRules.paired_event?(o)
      end
    end

    test "an open-world event above the quest's level: Sample the Brew (38) names Aggregor the Dust Eater (45)" do
      assert BezgelorWorld.PublicEvent.Definitions.get(588).id == 588
      assert ObjectiveRules.event_stand_in?(event_objective(7913, 588))
    end
  end

  test "Dark Moodie Magic waits for the final Ancient Skeleton, not the marker or Skullcano" do
    {:ok, info} = Info.get(5501)
    [tamper, fight] = info.objectives

    assert Info.optional?(tamper)
    assert %{id: 16_341, type: 2, data: 23_790, count: 1, locations: [17_531]} = fight
    refute ObjectiveRules.event_stand_in?(fight)
    refute ObjectiveRules.location_objective?(fight)
    refute ObjectiveRules.matches?(fight, {:kill, 23_775}, [7690])
    assert ObjectiveRules.matches?(fight, {:kill, 23_790}, [7690])

    quest = %{id: 5501, state: 1, flags: 0, objectives: [0, 0], reset: nil}
    refute QuestLog.waiting_for_event?(%QuestLog{quests: %{5501 => quest}}, 148)
  end

  describe "an instance's event in a world that is none of the quest's (#2020)" do
    test "is stood in for by the marker at any level: the run is in another world" do
      # In Too Deep (46) names Leveling the Field (422, the Hycrest Insurrection, world 1149); Field Study (39) the
      # Hycrest Insurrection (15); Overlord quests (50) the Ultimate Protogames (50); Heresy Cubed (45) a battleground.
      for {quest, event} <- [
            {7670, 422},
            {7753, 419},
            {8075, 419},
            {9493, 594},
            {9494, 595},
            {5724, 165},
            {6919, 320},
            {7068, 339},
            {7069, 339},
            {7095, 340},
            {7426, 367},
            {7464, 369},
            {8095, 445},
            {7372, 366},
            {8568, 366}
          ] do
        o = event_objective(quest, event)
        assert o.locations != [], "quest #{quest}: a marker"
        assert ObjectiveRules.event_stand_in?(o), "quest #{quest}, event #{event}"

        assert ObjectiveRules.location_objective?(o),
               "quest #{quest}: being at the marker does it"
      end
    end

    test "In Too Deep's defend step is done at the Locked Cryo Pod's marker, like its Exile twin's" do
      dominion = event_objective(7670, 422)
      assert %{id: 14_409, locations: [31_446]} = dominion
      {:ok, exile} = Info.get(8127)
      twin = Enum.find(exile.objectives, &(&1.type == 25))
      assert ObjectiveRules.event_stand_in?(twin)
    end
  end

  describe "waits for the run" do
    test "an open-world event of the quest's own world, at its level: Experiment Extermination (35)" do
      o = event_objective(8914, 553)
      assert BezgelorWorld.PublicEvent.Definitions.get(553).id == 553
      refute ObjectiveRules.event_stand_in?(o)
      refute ObjectiveRules.paired_event?(o)
    end
  end

  describe "a quest that waits for an event" do
    defp log(quest_id, event_id) do
      {:ok, info} = Info.get(quest_id)

      objectives =
        for o <- info.objectives,
            do: if(o.type == 25 and o.data == event_id, do: 0, else: Info.max_progress(o))

      %QuestLog{
        quests: %{
          quest_id => %{id: quest_id, state: 1, flags: 0, objectives: objectives, reset: nil}
        }
      }
    end

    test "waiting_for_event?/2 is true while the CompleteEvent objective is open" do
      assert QuestLog.waiting_for_event?(log(8914, 553), 553)
      refute QuestLog.waiting_for_event?(log(8914, 553), 548)
      refute QuestLog.waiting_for_event?(%QuestLog{}, 553)
      refute QuestLog.waiting_for_event?(nil, 553)
    end

    test "it is false once the objective is complete" do
      {:ok, info} = Info.get(8914)
      done = for o <- info.objectives, do: Info.max_progress(o)

      full = %QuestLog{
        quests: %{8914 => %{id: 8914, state: 1, flags: 0, objectives: done, reset: nil}}
      }

      refute QuestLog.waiting_for_event?(full, 553)
    end
  end
end
