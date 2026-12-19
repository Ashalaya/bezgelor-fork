defmodule BezgelorWorld.Quest.RestoringTheBalanceTest do
  @moduledoc """
  Restoring the Balance (Quest2 6677, Celestion, Emberwood): "Descend deep within the Embertrees to
  make a connection to the Weave". Its first two steps are "Locate the Western Embertree"
  (QuestObjective 10387, EnterArea, map marker WorldLocation2 23810) and "Commune with the Shrine of
  Protection in the Western Embertree" (10389, SucceedCSI on the Shrine of Protection 30825, sequential:
  it waits for the first). The marker 23810 is at the tree's entrance on the ground (y -909.2, the
  terrain there -909.6); the shrine stands in the cave under the tree, 26.7 m across and 31.2 m below
  it (y -940.4 under terrain at -905.1), in WorldZone 1641 "Western Embertree", whose exit location is
  the marker 23810.

  Report 425 (Western Embertree, the cave under the tree at y -944.4): "if the commune is done below the
  tree the quest cannot be completed".
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 6677
  @shrine 30_825
  @exile 167
  # Shrine of Protection 30825 in the cave (creature_spawns.json, world 51).
  @shrine_at {1205.498, -940.3513, -3110.658}
  # The marker 23810 of "Locate the Western Embertree", at the entrance.
  @entrance {1199.309, -909.153, -3084.690}
  # Report 425: where the player stood, in the cave under the tree.
  @below_the_tree {1178.3, -944.4, -3108.0}
  @western_embertree 1641
  @emberwood 1620

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  setup do
    id = 66_770_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: 51, instance_id: 667_700 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "walking in at the entrance and down to the shrine, the Exile locates the tree and communes",
       %{id: id, zone: zone} do
    {ex, ey, ez} = @entrance

    guid =
      enter(zone, connection(),
        id: id,
        position: {ex, ey, ez + 30.0},
        character: [level: 7, faction_id: @exile, race: 1]
      )

    collect_packets(200)
    Instance.zone_entered(zone, guid, @emberwood)
    Instance.player_moved(zone, guid, @entrance, nil)
    assert eventually(fn -> objectives(id) == [1, 0, 0, 0, 0, 0] end, 3_000)

    Instance.zone_entered(zone, guid, @western_embertree)
    commune(zone, guid)
    assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0, 0] end, 8_000)
  end

  test "below the tree, in the Western Embertree, the commune counts", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @below_the_tree,
        character: [level: 7, faction_id: @exile, race: 1]
      )

    collect_packets(200)
    Instance.zone_entered(zone, guid, @western_embertree)
    Instance.player_moved(zone, guid, @below_the_tree, nil)
    commune(zone, guid)
    assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0, 0] end, 8_000)
  end

  # Stand beside the shrine and use it (its activate spell 39247 "Communing", a 5 s cast, 5 m).
  defp commune(zone, guid) do
    {sx, sy, sz} = @shrine_at
    Instance.player_moved(zone, guid, {sx - 2.0, sy, sz}, nil)
    [shrine | _] = creatures_of(zone, @shrine, @shrine_at, 2.0)
    Instance.activate_unit(zone, guid, shrine.entity.guid, :cast, 21)
  end
end
