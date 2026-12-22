defmodule BezgelorWorld.Quest.TorineBattlecallTest do
  @moduledoc """
  Issue 2342: "Torine Battlecall" (6558, Wilderrun) could not be handed in. Its last step reads "Speak to Dorian
  via the datachron" (Quest2 flag 0x8), but no Creature2 row has 6558 in `questIdReceive`, neither Dorian Walker
  nor anyone else. The client takes the contact of its hand-in button from those rows, so it showed no button and
  no marker, and the quest stayed achieved for good. The server hands it in once its step is done
  (`PlayerQuests.hand_in_unreceived/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog, Relations}

  @quest 6558
  # The Torine Pumera Relic of "Find the Torine Pumera Relic" (10179), a captured spawn.
  @relic 29_736
  @relic_at {2082.527, -764.9241, -2256.99}

  @accepted QuestLog.state(:accepted)
  @achieved QuestLog.state(:achieved)
  @completed QuestLog.state(:completed)

  test "6558 is the one given quest handed in over the datachron that no creature receives" do
    assert {:ok, info} = Info.get(@quest)
    assert Info.communicator_received?(info)
    assert Relations.receivers(@quest) == []

    unreceived =
      for row <- Store.list(:quests),
          id = Map.get(row, :id) || Map.get(row, :ID),
          {:ok, info} <- [Info.get(id)],
          Info.unreceived?(info),
          do: id

    assert unreceived == [@quest]
  end

  describe "in Wilderrun" do
    setup do
      id = 75_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      zone = start_zone(world_id: 22, instance_id: 850_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "issue 2342: finding the relic completes the quest", %{id: id, zone: zone} do
      save(id, @quest, @accepted, [0])
      guid = enter_near(zone, id)
      assert state(id, @quest) == @accepted

      assert [relic] = creatures_of(zone, @relic, @relic_at, 1.0)
      Instance.activate_unit(zone, guid, relic.entity.guid, :cast, 1)

      assert eventually(fn -> state(id, @quest) == @completed end, 5_000)
    end

    test "a player who already has it achieved is done with it on entering the zone", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, @achieved, [1])
      enter_near(zone, id)
      assert eventually(fn -> state(id, @quest) == @completed end, 2_000)
    end

    test "control: Waters of Life (6195), which Victor Lazarin receives, waits for the player's call",
         %{
           id: id,
           zone: zone
         } do
      assert {:ok, info} = Info.get(6195)
      assert Info.communicator_received?(info)
      save(id, 6195, @achieved, [1, 18])
      guid = enter_near(zone, id)
      _ = Instance.info(zone)
      assert state(id, 6195) == @achieved

      Instance.quest_complete(zone, guid, 6195, 0, true)
      assert eventually(fn -> state(id, 6195) == @completed end, 2_000)
    end
  end

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp state(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:state]

  defp enter_near(zone, id) do
    {x, y, z} = @relic_at

    enter(zone, connection(),
      id: id,
      position: {x + 1.0, y, z},
      character: [level: 36, faction_id: 167],
      health: 1_000_000
    )
  end
end
