defmodule BezgelorWorld.Quest.DesignedCallsTest do
  @moduledoc """
  Designed communicator calls (`BezgelorWorld.Quest.DesignedCalls`, `designed_calls.json`).

  The data file holds no call since issue 986 took out 8944 "Ability Training 101": the quest was off
  before launch (the basis of its record in `retired`). The first tests read the data file: no call
  rings, and a player who holds 8944 from 1.2.1 or 1.2.2 can still hand it in at the M.A.C. The others
  test the mechanism with the record 1.2.1 shipped for 8944, put in place for each test. Synchronous:
  the records are global (`:persistent_term`), and so are the quest infos built with them
  (`Quest.Info.reset/0`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{DesignedCalls, Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @exile 167
  # World 51 (the Exile continent).
  @world 51
  @northern_wilds 35
  @dominion_faction 166
  # The M.A.C. at Settler's Reach: giver and receiver of 8944.
  @mac 54_658

  # The record of 1.2.1 and 1.2.2 (designed_calls.json before issue 986).
  @record %{
    id: "designed-8944",
    questIdDelivered: 8944,
    worldZoneId: @northern_wilds,
    minLevel: 4,
    factionId: @exile,
    quest00: 8944,
    state00: 0,
    questPrerequisiteId: 0
  }

  # The records, and the quest infos built with them, read again from the data file.
  defp from_file do
    :persistent_term.erase({DesignedCalls, :all})
    :persistent_term.erase({DesignedCalls, :retired})
    Info.reset()
  end

  defp wilds_info(level, overrides \\ %{}) do
    # Far above any database character's id: the calls save quest state under it in the shared test quest store.
    character = %{id: 7_000_007, level: level, race: 1, class: 1, faction_id: @exile}
    Map.merge(%{character: character, quests: QuestLog.new()}, overrides)
  end

  defp state_changes(out), do: for({:player, :server_quest_state_change, _} = p <- out, do: p)

  # The (quest, state) the packets carry (quest id 15 bits, state uint32).
  defp states(out) do
    for {:player, :server_quest_state_change, data} <- out do
      alias BezgelorProtocol.PacketReader
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  describe "the data file (issue 986)" do
    setup do
      from_file()
      on_exit(&from_file/0)
    end

    test "it rings no call, and lists 8944 as the quest of a call taken out" do
      assert DesignedCalls.all() == []
      assert DesignedCalls.quest_overrides() == %{}
      assert DesignedCalls.retired_quest_ids() == [8944]
    end

    test "an Exile at level 4 entering Northern Wilds is not given 8944" do
      {info, out} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)
      assert QuestLog.quest_state(info.quests, 8944) == nil
      refute Enum.any?(states(out), &match?({8944, _}, &1))

      {info, out} = PlayerQuests.designed_calls(put_in(info.character.level, 5))
      assert QuestLog.quest_state(info.quests, 8944) == nil
      assert state_changes(out) == []
    end

    # 1.2.1 and 1.2.2 started it (Achieved at once: it has no objectives); the client offers no hand-in
    # dialog for it (Prerequisite 6232 on the quest and its M.A.C.).
    test "a player who holds 8944 from 1.2.1 or 1.2.2 hands it in at the M.A.C." do
      info = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 2}])})
      {info, out} = PlayerQuests.interacted(info, @mac)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:completed)
      assert {8944, 3} in states(out)
    end
  end

  describe "a designed call (the record 1.2.1 shipped for 8944, put in place for these tests)" do
    setup do
      :persistent_term.put({DesignedCalls, :all}, [@record])
      Info.reset()
      on_exit(&from_file/0)
    end

    # The client cannot offer 8944 (Prerequisite 6232, "Level < 1", on the quest and its M.A.C.), so the
    # call starts it: Accepted, and Achieved at once as it has no objectives.
    test "an Exile at level 4 entering Northern Wilds hears it: 8944 is started, not Mentioned" do
      {info, out} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)

      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
      assert {8944, 1} in states(out)
      assert {8944, 5} not in states(out)
    end

    test "the call started once rings once, whatever the client sends about it" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(5), @world, @northern_wilds)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)

      assert {_, out} = PlayerQuests.designed_calls(info)
      assert state_changes(out) == []

      # ClientCommunicatorAction for it, withdrawn or engaged: nothing changes, nothing is sent again.
      for engaged <- [false, true, false] do
        {after_action, out} = PlayerQuests.communicator_action(info, 8944, engaged)
        assert states(out) == []
        assert QuestLog.quest_state(after_action.quests, 8944) == QuestLog.state(:achieved)
      end
    end

    test "it rings when the level rises or a quest changes, not only on zone entry" do
      {info, out} = PlayerQuests.zone_entered(wilds_info(3), @world, @northern_wilds)
      assert state_changes(out) == []
      assert QuestLog.quest_state(info.quests, 8944) == nil

      info = put_in(info.character.level, 4)
      {info, out} = PlayerQuests.designed_calls(info)
      assert {8944, 1} in states(out)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
    end

    test "a Mentioned 8944 from before (stored by an earlier build) is started too" do
      old = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 5}])})
      {info, out} = PlayerQuests.designed_calls(Map.put(old, :world_zone_id, @northern_wilds))
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
      assert {8944, 1} in states(out)
    end

    test "it does not ring elsewhere, for a character who has the quest, or for a Dominion one" do
      {_, out} = PlayerQuests.zone_entered(wilds_info(4), @world, 1088)
      assert state_changes(out) == []

      has = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 1, objectives: [0]}])})
      {info, out} = PlayerQuests.designed_calls(Map.put(has, :world_zone_id, @northern_wilds))
      assert out == []
      assert QuestLog.quest_state(info.quests, 8944) == 1

      done = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 3}])})
      assert {_, []} = PlayerQuests.designed_calls(Map.put(done, :world_zone_id, @northern_wilds))

      hidden = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 7}])})

      assert {_, []} =
               PlayerQuests.designed_calls(Map.put(hidden, :world_zone_id, @northern_wilds))

      dominion = put_in(wilds_info(4).character.faction_id, @dominion_faction)
      {info, out} = PlayerQuests.zone_entered(dominion, @world, @northern_wilds)
      assert state_changes(out) == []
      assert QuestLog.quest_state(info.quests, 8944) == nil
    end

    # The M.A.C.'s own dialog for 8944 is the client's (a Trainer, interaction type 0x2A, while the quest
    # carries the unmeetable Prerequisite 6232), so talking to it hands the quest in from the server's side.
    test "talking to the M.A.C. hands in the started quest" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)

      {info, out} = PlayerQuests.interacted(info, @mac)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:completed)
      assert {8944, 3} in states(out)
    end

    test "talking to someone else does not hand it in" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)
      {info, out} = PlayerQuests.interacted(info, 54_652)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
      assert states(out) == []
    end

    test "8944 Ability Training 101: ignored, it leaves Recent Calls and the call does not start it" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(3), @world, @northern_wilds)
      {info, out} = PlayerQuests.set_ignored(info, 8944, true)
      assert [_] = state_changes(out)
      assert QuestLog.quest_state(info.quests, 8944) == 7

      # Not started: not on a quest change, nor at the next zone entry, nor after a relog.
      info = put_in(info.character.level, 4)
      assert {info, []} = PlayerQuests.designed_calls(info)
      {info, out} = PlayerQuests.zone_entered(info, @world, @northern_wilds)
      assert state_changes(out) == []
      assert %{quest_id: 8944, state: 7} in QuestLog.init_packet(info.quests).inactive

      # Unignore from the quest log: Mentioned again, and the next check starts it.
      {info, _} = PlayerQuests.set_ignored(info, 8944, false)
      assert QuestLog.quest_state(info.quests, 8944) == 5
      {info, out} = PlayerQuests.designed_calls(info)
      assert {8944, 1} in states(out)
      assert QuestLog.quest_state(info.quests, 8944) == 2
    end

    # 8944 "Ability Training 101" (Exile, Northern Wilds) is rung by the designed call 8944. Its own
    # Prerequisite is 6232, "Level < 1" (prerequisites.json), which no character meets, so the accept
    # was refused with :prerequisites after the player had answered the call (issue #986).
    test "8944 is accepted from its missed call (its designed record replaces the unmeetable Prerequisite)" do
      info = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 5}])})
      assert QuestLog.quest_state(info.quests, 8944) == 5

      {info, _out} = PlayerQuests.accept(info, 8944, 300, %{visible_creatures: [], unit: %{}})
      assert QuestLog.quest_state(info.quests, 8944) in [1, 2]
    end
  end
end
