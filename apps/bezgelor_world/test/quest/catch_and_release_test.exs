defmodule BezgelorWorld.Quest.CatchAndReleaseTest do
  @moduledoc """
  Catch and Release (6674, Celestion, Emberwood beside Greenbough Glen), player report 314: "only the
  first critter spawns; the others never appear", the quest at objective 10349 1/5.

  The quest has three steps: "Catch Singed critters" (10345: ActivateTargetGroup, TargetGroup 3605 = the
  Singed Jabbit 30654, Singed Splorg 30664 and Singed Vind 30666, count 5), "Release Saved critters in a
  safe place" (10349: SpellSuccess, Spell4 34448 "Q6674 Releasing Critters", count 5) and a hidden third.
  The capture places 25 Singed critters in area 1585 (creature_spawns.json, world 51). Each is caught
  with its activate spell 35345 "Q6674 - Catch Despawn" (Activate, then DespawnUnit), and comes back by
  its spawn's 300 s respawn.

  This test plays the quest through the zone: every captured critter is in the world, five different
  ones are caught one after another, and the release ability credits five times.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 51
  @quest 6674
  @critters [30_654, 30_664, 30_666]
  @release 34_448
  # Report 314's player.
  @reporter {1384.1, -916.8, -2911.7}

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: @world, instance_id: 810_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp save(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 0,
        objectives: objectives,
        reset: nil
      })

  defp progress(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives])

  defp critters(zone),
    do: Enum.flat_map(@critters, &creatures_of(zone, &1, @reporter, 1_000.0))

  defp tuple(p) when is_tuple(p), do: p
  defp tuple(p) when is_list(p), do: List.to_tuple(p)

  test "every captured Singed critter is in the world", %{zone: zone} do
    assert length(critters(zone)) == 25
  end

  test "five different critters can be caught one after another", %{id: id, zone: zone} do
    save(id, [0, 0, 0])
    [first | _] = all = critters(zone)

    guid =
      enter(zone, connection(),
        id: id,
        position: tuple(first.entity.position),
        character: [level: 6]
      )

    collect_packets(200)

    all
    |> Enum.take(5)
    |> Enum.with_index(1)
    |> Enum.each(fn {critter, n} ->
      Instance.player_moved(zone, guid, tuple(critter.entity.position), {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, guid, critter.entity.guid)

      assert eventually(fn -> match?([^n | _], progress(id)) end, 5_000),
             "catch #{n} (#{critter.entity.creature_id}) not credited: #{inspect(progress(id))}"

      collect_packets(300)
    end)

    # The others are still there to catch, and only the caught ones left the player's view.
    assert length(critters(zone)) == 20

    caught = all |> Enum.take(5) |> MapSet.new(& &1.entity.guid)
    {world, instance} = zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    hidden = get_in(state.player_info, [guid, :hidden_units]) || MapSet.new()
    assert MapSet.subset?(hidden, caught), "hidden beyond the caught: #{inspect(hidden)}"
  end

  test "the release ability credits every release, not only the first", %{id: id, zone: zone} do
    save(id, [5, 0, 0])
    guid = enter(zone, connection(), id: id, position: @reporter, character: [level: 6])
    collect_packets(200)

    for n <- 1..5 do
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @release,
        target_id: 0,
        client_cast_id: n
      })

      assert eventually(fn -> match?([5, ^n | _], progress(id)) end, 6_000),
             "release #{n} not credited: #{inspect(progress(id))}"

      collect_packets(300)
    end
  end
end
