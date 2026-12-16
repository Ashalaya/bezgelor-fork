defmodule BezgelorWorld.Quest.OpeningDoorsDatacubesTest do
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.{CreatureViewers, Progress}
  alias BezgelorWorld.Progress.{MemoryStore, PlayerCache}

  @world 2173
  @pairs [
    {573, 48_443, 48_444, {-0.079, -146.838, -151.658}},
    {574, 48_445, 48_446, {-0.079, -144.464, -110.845}},
    {575, 48_447, 48_448, {0.0, -768.0, 270.0}}
  ]

  setup do
    for {id, known, fresh, _} <- @pairs do
      for creature <- [known, fresh] do
        fixture(:creatures, creature, %{})
        fixture(:creatures_full, creature, %{factionId: 219, minLevel: 1, maxLevel: 1})
      end

      fixture(:datacubes, id, %{datacubeTypeEnum: 0})

      fixture(:creature_datacubes, known, %{
        datacubeId: id,
        datacubeVolumeId: 0,
        spell4IdActivate: 0,
        activateSpellCastTime: 0,
        description: ""
      })
    end

    zone =
      start_zone(
        world_id: @world,
        instance_id: System.unique_integer([:positive]),
        instance: %{kind: :micro, difficulty: 0, owner: {:group, 1563}},
        scripts: [{:map, [@world], BezgelorWorld.Scripts.OpeningDoors, nil}]
      )

    {:ok, zone: zone}
  end

  for {cube, known, fresh, position} <- @pairs do
    test "discovering #{cube} swaps only the reader's model immediately and survives login", %{
      zone: zone
    } do
      position = unquote(Macro.escape(position))
      id = 156_300 + System.unique_integer([:positive])
      character = %{id: id, name: "Reader", level: 22, class: 1, race: 1, faction_id: 167}
      conn = connection()
      visitor_conn = connection()
      MemoryStore.reset(id)

      on_exit(fn ->
        Progress.stop(id)
        MemoryStore.reset(id)
        CreatureViewers.remove_all(conn)
        CreatureViewers.remove_all(visitor_conn)
      end)

      {:ok, _} = Progress.start_tracker(conn, character)
      player = enter(zone, conn, id: id, position: position, character: character)
      Progress.attach_zone(id, zone, player)
      visitor = enter(zone, visitor_conn, id: id + 1_000_000, position: position)

      [known] = creatures_of(zone, unquote(known), position, 3.0)
      [fresh] = creatures_of(zone, unquote(fresh), position, 3.0)
      assert fresh.entity.position == known.entity.position

      # The lab cubes float above their pedestals and are usable from the platform floor.
      if unquote(cube) in [573, 574] do
        assert fresh.spawn_def.keep_height and known.spawn_def.keep_height
        {x, floor, z} = position
        assert {^x, height, ^z} = fresh.entity.position
        assert_in_delta height - floor, 2.88, 0.02
      end

      known_guid = known.entity.guid
      fresh_guid = fresh.entity.guid
      assert_only(zone, player, fresh_guid, known_guid)
      CreatureViewers.add(fresh_guid, conn)
      CreatureViewers.add(fresh_guid, visitor_conn)

      # Neither kind of activation may reach the lore tracker for a hidden model.
      Instance.activate_unit(zone, player, known_guid, :plain)
      Instance.activate_unit(zone, player, known_guid, :cast, 1)
      _ = Instance.info(zone)
      assert {:ok, before} = Progress.state(id)
      assert before.lore.datacubes == %{}

      # This visitor has no Dominion event. A cast on the visible model must still
      # discover the lore, including for the Exile quest on the same map.
      refute Map.has_key?(script_state(zone, "OpeningDoors"), player)
      Instance.activate_unit(zone, player, fresh_guid, :cast, 2)
      assert_receive {:sent, :server_datacube_update, _, :ok}, 6_000

      assert_receive {:sent, :server_entity_destroy, <<^fresh_guid::little-32, _::binary>>, :ok},
                     3_000

      assert_receive {:sent, :server_entity_create, <<^known_guid::little-32, _::binary>>, :ok},
                     3_000

      assert_only(zone, player, known_guid, fresh_guid)
      assert_only(zone, visitor, fresh_guid, known_guid)
      assert conn in CreatureViewers.viewers(known_guid)
      refute conn in CreatureViewers.viewers(fresh_guid)
      assert visitor_conn in CreatureViewers.viewers(fresh_guid)
      refute visitor_conn in CreatureViewers.viewers(known_guid)

      Instance.leave(zone, player)
      Progress.stop(id)
      assert PlayerCache.datacubes(id) == %{}
      {:ok, _} = Progress.start_tracker(conn, character)
      player = enter(zone, conn, id: id, position: position, character: character)
      assert_only(zone, player, known_guid, fresh_guid)
    end
  end

  defp assert_only(zone, player, shown, hidden) do
    units = Instance.hidden_units(zone, player)
    assert MapSet.member?(units, hidden)
    refute MapSet.member?(units, shown)
  end

  defp fixture(table, id, row) do
    name = String.to_existing_atom("bezgelor_data_#{table}")

    if :ets.insert_new(name, {id, Map.put(row, :id, id)}) do
      on_exit(fn -> :ets.delete(name, id) end)
    end
  end
end
