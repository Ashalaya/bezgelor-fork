defmodule BezgelorWorld.Quest.UnservedDailiesTest do
  @moduledoc """
  A rotating daily that cannot be finished here is not handed out; one already in the log is left alone
  (`BezgelorWorld.Quest.UnservedDailies`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations, UnservedDailies}

  # "Adventure: Veteran War of the Wilds" (Exile), and "Dungeon: Prime Stormtalon's Lair", which can be finished.
  @unserved 9865
  @served 9843

  defp ctx(quest_id) do
    %{
      visible_creatures: MapSet.new(Relations.givers(quest_id)),
      level: 50,
      race: 1,
      class: 1,
      faction: 167,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-20 12:00:00Z]
    }
  end

  defp all, do: UnservedDailies.by_reason() |> Map.values() |> List.flatten()

  test "a new one is refused, a daily that can be finished is taken" do
    assert {:error, :daily_not_served} =
             QuestLog.accept(QuestLog.new(), @unserved, ctx(@unserved))

    assert {:ok, log, _} = QuestLog.accept(QuestLog.new(), @served, ctx(@served))
    assert QuestLog.quest_state(log, @served) == QuestLog.state(:accepted)
  end

  test "one the player already has stays in the log, as it is" do
    held = %{id: @unserved, state: 1, flags: 2, objectives: [0], reset: nil}
    log = QuestLog.new([held])

    assert %{state: 1, objectives: [0]} = log.quests[@unserved]
    assert {:error, :already_in_progress} = QuestLog.accept(log, @unserved, ctx(@unserved))
    assert %{active: [%{quest_id: @unserved}]} = QuestLog.init_packet(log)
  end

  test "each is listed once and is a quest of a rotating group" do
    assert all() == Enum.uniq(all())

    for id <- all() do
      {:ok, quest} = Store.get(:quests, id)
      assert quest.periodicQuestGroupId > 0, "quest #{id}"
    end
  end

  test "a listed step that nothing counts is still counted by nothing, and a missing receiver still has no call" do
    counted =
      Map.merge(
        ObjectiveRules.event_success_objectives(),
        ObjectiveRules.prime_event_success_objectives()
      )

    %{uncounted: uncounted, no_receiver: no_receiver} = UnservedDailies.by_reason()

    for id <- uncounted do
      {:ok, info} = Info.get(id)

      assert Enum.any?(info.objectives, fn objective ->
               not Map.has_key?(counted, objective.id) and
                 not ObjectiveRules.location_objective?(objective)
             end),
             "quest #{id} may be finished now: take it out of the list"
    end

    for id <- no_receiver do
      {:ok, info} = Info.get(id)
      refute Info.communicator_received?(info) or Info.call_turn_in?(info), "quest #{id}"
    end
  end
end
