defmodule BezgelorWorld.Quest.AbandonFreesLogTest do
  @moduledoc """
  Abandoning a quest takes it out of the quest log and frees its slot (reports 990, 1289, 1356: "Touring
  Woodhaven", "Expedition: Lost in the Ring" and "They Came from Fragment Zero!" stayed in the log after an
  abandon, one log at 40 of 40).

  The quests named: Touring Woodhaven 9087 (Quest2 type 11), Expedition: Lost in the Ring 9873 (type 6) and
  Expedition: They Came from Fragment Zero! 10126 (type 11). None has flag 0x4000 (cannot abandon) or 0x8000,
  and no CommunicatorMessages row delivers any of them (`questIdDelivered`), so an abandon deletes them
  (NexusForever `QuestManager.QuestAbandon`) rather than leaving them Mentioned.

  The abandon is sent as the client sends it, ClientQuestAbandon through its handler. The client is told
  Abandoned (QuestState 6), the stored row goes, and the log loaded at the next entry no longer holds it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.WriteBehind
  alias BezgelorProtocol.{PacketReader, PacketRegistry, PacketWriter}
  alias BezgelorWorld.Quest.{DbStore, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4976
  @position {1063.3, -949.5, -2476.4}
  @quests [9087, 9873, 10_126]

  setup do
    world_id = 976_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 1, race: 1, level: 10, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  defp abandon(zone, guid, quest_id) do
    {world_id, instance_id} = zone
    state = %{session_data: %{world_id: world_id, instance_id: instance_id, entity_guid: guid}}
    handler = PacketRegistry.lookup(:client_quest_abandon)

    payload =
      PacketWriter.new() |> PacketWriter.write_bits(quest_id, 15) |> PacketWriter.to_binary()

    assert {:ok, ^state} = handler.handle(payload, state)
  end

  defp state_change(quest_id) do
    assert_receive {:sent, :server_quest_state_change, data}, 5_000
    {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, _} = PacketReader.read_uint32(r)
    if id == quest_id, do: state, else: state_change(quest_id)
  end

  test "an abandoned quest leaves the log and frees its slot", %{zone: zone} do
    for id <- @quests do
      {:ok, info} = BezgelorWorld.Quest.Info.get(id)
      objectives = Enum.map(info.objectives, fn _ -> 0 end)

      MemoryStore.save_quest(@character_id, %{
        id: id,
        state: 1,
        flags: 0,
        objectives: objectives,
        reset: nil
      })
    end

    before = QuestLog.counted_active(PlayerQuests.load(%{id: @character_id}))
    guid = enter(zone)

    for id <- @quests do
      abandon(zone, guid, id)
      assert state_change(id) == QuestLog.state(:abandoned)
    end

    stored = MemoryStore.dump(@character_id).quests
    for id <- @quests, do: refute(Map.has_key?(stored, id), "quest #{id} is still stored")

    # The log the next entry loads.
    log = PlayerQuests.load(%{id: @character_id})
    for id <- @quests, do: assert(QuestLog.quest_state(log, id) == nil)
    assert QuestLog.counted_active(log) == before - length(@quests)
  end

  test "an abandon written behind a progress save leaves no row", %{} do
    {_account, character} = account_with_character()
    cid = character.id

    for id <- @quests do
      :ok = DbStore.save_quest(cid, %{id: id, state: 1, flags: 0, objectives: [0], reset: nil})
      :ok = DbStore.save_quest(cid, %{id: id, state: 1, flags: 0, objectives: [1], reset: nil})
      :ok = DbStore.delete_quest(cid, id)
    end

    :ok = WriteBehind.flush(cid)
    loaded = DbStore.load(cid)

    for id <- @quests,
        do: refute(Enum.any?(loaded, &(&1.id == id)), "quest #{id} is still stored")
  end
end
