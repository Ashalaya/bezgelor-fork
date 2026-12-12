defmodule BezgelorWorld.Quest.QuestChangeCallsTest do
  @moduledoc """
  Server-started communicator calls (CommunicatorMessages Flags & 1) were rung on a zone entry only.
  Call 2596 (Caretaker 26071, WorldZone 1310) delivers "Automated Repairs" (5860). Its prerequisite
  is "Eldan Insecurity" (5857) done and "Seizing Control" (5859) taken, so a player who takes or
  completes 5859 while already inside WorldZone 1310 never met the call at an entry, and nothing rang
  it again. Production: 42 of 163 characters who completed 5859 have no 5860 at all.

  `PlayerQuests.quest_changed/3` rings the zone's calls when a quest's state changes (accept, achieve,
  complete, abandon), and not on an objective tick: a tick cannot change a prerequisite, so ringing on
  it only repeats the check.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @dominion 166
  @elder_cube_zone 1310
  @world 1387
  @caretaker_call 2596
  # The gap between two calls (`:communicator_call_gap_ms`, 10 s): the zone entry rings one call
  # (7903, Lighting the Way) and the next waits for it to pass.
  @gap_ms 10_000

  # Done before "Automated Repairs": Find Artemis Zin, Eldan Insecurity, Introduction to the Caretaker,
  # Enter the Station.
  @before_seizing [5856, 5857, 6789, 5868]

  defp info(quests) do
    character = %{id: 9, level: 4, race: 12, class: 4, faction_id: @dominion}
    %{character: character, quests: QuestLog.new(quests)}
  end

  defp calls(out) do
    for {:player, :server_communicator_message, data} <- out do
      {:ok, id, _} =
        BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

      id
    end
  end

  # The player inside WorldZone 1310, the zone entry done (its own call rung, nothing else).
  defp inside_zone(quests) do
    {info, _out} = PlayerQuests.zone_entered(info(quests), @world, @elder_cube_zone)
    info
  end

  defp with_quests(info, quests), do: %{info | quests: QuestLog.new(quests)}

  # A time past the gap since the last call, so the next call is not held back by it.
  defp later(info), do: %{now: Map.get(info, :last_call_at, 0) + @gap_ms + 1}

  defp done(ids), do: Enum.map(ids, &%{id: &1, state: 3})

  defp seizing(state, objectives \\ [0, 0, 0, 0, 0, 0]),
    do: %{id: 5859, state: state, flags: 0, objectives: objectives, reset: nil}

  test "completing 5859 in WorldZone 1310 rings the Caretaker's call 2596 without leaving the zone" do
    base = done(@before_seizing)
    info = inside_zone(base)
    done_now = with_quests(info, base ++ [seizing(3)])
    {info, out} = PlayerQuests.quest_changed(done_now, info.quests, later(info))
    assert @caretaker_call in calls(out)

    # Once per session: a later state change does not ring it again.
    {_info, out} = PlayerQuests.quest_changed(info, info.quests, later(info))
    refute @caretaker_call in calls(out)
  end

  test "an objective tick in WorldZone 1310 does not ring the call" do
    # 5859 taken (accepted), no progress: the call is deliverable but has not rung in this session.
    info = inside_zone(done(@before_seizing))
    taken = with_quests(info, done(@before_seizing) ++ [seizing(1)])
    ticked = with_quests(info, done(@before_seizing) ++ [seizing(1, [1, 0, 0, 0, 0, 0])])

    {_info, out} = PlayerQuests.quest_changed(ticked, taken.quests, later(info))
    refute @caretaker_call in calls(out)
  end

  test "a quest change with no zone or world is a no-op" do
    info = inside_zone(done(@before_seizing))
    changed = with_quests(info, done(@before_seizing) ++ [seizing(3)])

    {_info, out} =
      PlayerQuests.quest_changed(Map.delete(changed, :world_zone_id), info.quests, later(info))

    assert out == []

    {_info, out} =
      PlayerQuests.quest_changed(Map.put(changed, :world_id, nil), info.quests, later(info))

    assert out == []
  end
end
