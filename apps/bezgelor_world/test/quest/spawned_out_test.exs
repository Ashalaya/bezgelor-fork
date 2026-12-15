defmodule BezgelorWorld.Quest.SpawnedOutTest do
  @moduledoc """
  "Spawned Out" (4987, Algoroc, GitHub #1170): the kill step 7111 (three Site 14 Augmentors, TargetGroup
  2135: 20996 and 21534) marks three points of Exo-Site 14 on the map. The capture has only the patrolling
  21534, none of them within 65 m of a marked point, so a player who went to the points found nothing there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  # WorldLocation2 14404, 14405 and 14406, the step's map markers.
  @markers [
    {4608.0, -1090.1, -4189.0},
    {4763.3, -1079.2, -4256.4},
    {4835.3, -1072.4, -4262.6}
  ]

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp zone,
    do: start_zone(world_id: 51, instance_id: 860_000 + System.unique_integer([:positive]))

  test "a Site 14 Augmentor stands at each of the three marked points" do
    zone = zone()

    for marker <- @markers do
      near = for c <- [20_996, 21_534], u <- creatures_of(zone, c, marker, 10.0), do: u
      assert near != [], "no augmentor within 10 m of the marker #{inspect(marker)}"
    end
  end

  test "the augmentors at the three marked points finish the quest", %{id: id} do
    MemoryStore.save_quest(id, %{
      id: 4987,
      state: 1,
      flags: 2,
      objectives: [1, 1, 1, 1, 0],
      reset: nil
    })

    zone = zone()

    guid =
      enter(zone, connection(),
        id: id,
        position: {4770.1, -1078.9, -4225.2},
        character: [level: 14, faction_id: 167],
        health: 1_000_000
      )

    for {x, y, z} = marker <- @markers do
      Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
      _ = Instance.info(zone)
      assert [unit] = creatures_of(zone, 20_996, marker, 10.0)
      refute MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)
      damage(zone, unit.entity.guid, guid, 10_000_000)
    end

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, 4987, :state]) == 2 end,
             5_000
           ),
           inspect(MemoryStore.dump(id)[:quests][4987])
  end
end
