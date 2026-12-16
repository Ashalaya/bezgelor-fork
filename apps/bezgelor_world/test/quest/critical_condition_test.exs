defmodule BezgelorWorld.Quest.CriticalConditionTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.InstanceSupervisor

  # WorldLocation2 37359, the Dominion restock marker at Inception's Stand.
  @marker {3505.449, -961.932, 222.520}

  setup do
    instance = System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(51, instance, %{id: 51, scripts: []})
    on_exit(fn -> InstanceSupervisor.stop_instance(51, instance) end)
    # Loading all of world 51 can exceed the script helper's ten-second wait.
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {51, instance}}
  end

  test "restocking both medical stations at Inception's Stand achieves Critical Condition", %{
    zone: zone
  } do
    stations = creatures_of(zone, 45_547, @marker, 14.73)
    assert length(stations) == 2

    creates = Enum.map(stations, &ServerEntityCreate.from_creature/1)
    assert Enum.sort(Enum.map(creates, & &1.active_prop_id)) == [1_624_941, 1_624_943]
    # The three captured stations at Raxen's Holdout already use bits 0 to 2.
    assert Enum.sort(Enum.map(creates, & &1.quest_checklist_idx)) == [3, 4]

    # The player has collected all twelve Emergency Medical Supplies.
    id = System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 5725, state: 1, flags: 2, objectives: [12, 0], reset: nil})

    player =
      enter(zone, connection(),
        id: id,
        position: @marker,
        character: [faction_id: 166, level: 26]
      )

    quest = fn -> MemoryStore.dump(id).quests[5725] end

    for {station, count} <- Enum.with_index(stations, 1) do
      Instance.activate_unit(zone, player, station.entity.guid, :cast, count)
      assert eventually(fn -> quest.().objectives == [12, count] end, 15_000)
    end

    assert %{state: 2, checklist: %{1 => 0b11000}} = quest.()
  end
end
