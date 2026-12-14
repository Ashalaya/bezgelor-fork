defmodule BezgelorWorld.Quest.GuardianOfTheGroveTest do
  @moduledoc """
  GitHub 1105: "The Guardian of the Grove" (Dominion 5650, Deradune, Wildwood Grove): after the grovekeeper is
  killed, the report says there is nothing left to do. The report's state: 5650 accepted, objective 8679 at 0/1.

  The quest has two steps. 8380 (KillCreature 24521, "Kill the Grove Guardian") and the sequential 8679
  (SucceedCSI 12, flags 0x7, data 25414 "Aurin Portal", "Destroy the Aurin Portal", marker WorldLocation2 18925),
  then the call turn-in ("Report to ... via your Datachron", quest flags 0x0C). The portal is Creature2 25414
  ("Q5650 Aurin Portal - Invisible Box", activate spell 1817), captured at the marker in world 22.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5650
  @guardian 24_521
  @portal 25_414

  defp quest_info(objectives),
    do: %{
      character: %{id: nil, level: 13, faction_id: 166},
      guid: 1,
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])
    }

  defp quest(info), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest))

  defp states(out) do
    for {:player, :server_quest_state_change, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  test "the quest's steps are the guardian's kill, then the portal" do
    {:ok, info} = Info.get(@quest)
    assert [kill, portal] = info.objectives
    assert kill.id == 8380 and kill.type == 2 and kill.data == @guardian
    assert portal.id == 8679 and portal.type == 12 and portal.data == @portal
    refute Info.hidden?(portal) or Info.optional?(portal)
  end

  test "killing the guardian completes the first step and leaves the portal to use" do
    {info, _out} = PlayerQuests.creature_killed(quest_info([0, 0]), @guardian, {:unit, 1})
    assert quest(info).objectives == [1, 0]
    assert quest(info).state == QuestLog.state(:accepted)
    assert PlayerQuests.unit_usable?(info, @portal, {:unit, 2})
  end

  test "using the portal after the kill achieves the quest" do
    {info, out} = PlayerQuests.activated(quest_info([1, 0]), @portal, 1_073_816_300)
    assert quest(info).objectives == [1, 1]
    assert quest(info).state == QuestLog.state(:achieved)
    assert {@quest, QuestLog.state(:achieved)} in states(out)
  end

  test "the achieved quest is handed in by the Datachron call" do
    {:ok, info} = Info.get(@quest)
    assert Info.communicator_received?(info)

    log =
      QuestLog.new([
        %{id: @quest, state: QuestLog.state(:achieved), flags: 2, objectives: [1, 1], reset: nil}
      ])

    assert {:ok, _log, _events} = QuestLog.complete(log, @quest, 0, true, %{})
  end

  test "the portal unit is spawned at its objective's marker in Wildwood Grove" do
    {:ok, %{creature_spawns: captured}} = BezgelorData.Store.get_creature_spawns(22)
    spawns = for s <- captured, s.creature_id == @portal, do: s

    assert [spawn | _] = spawns
    [x, _y, z] = spawn.position
    assert abs(x - -4351.5) < 2 and abs(z - -957.1) < 2
  end
end
