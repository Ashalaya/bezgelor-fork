defmodule BezgelorWorld.Zone.ElderootRefugeAftermathTest do
  @moduledoc """
  Elderoot Refuge in ruins (Everstar Grove): once "Everything You Ever Wanted to Know" (8784) is
  achieved, the player sees the crown and the camp burn, the dead, the weeping and fleeing settlers,
  the attack ships and the scorched Livingroot Keepers (`designed_scenery.json`); before, none of
  them was in the world. They stay out of the player's view while GC037 plays, and the settlers and
  ships move (`BezgelorWorld.Scripts.ElderootRefugeAftermath`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.{ElderootCinematics, ElderootRefugeAftermath}

  @camp {-525.0, -907.0, -3305.0}
  @elderoot 36_247
  @tree_at {-338.654, -909.635, -3263.055}
  @corpse 46_016
  @fleeing 46_754
  @ship 36_051

  test "the ruins are 44 units of world 990, every one gated on 8784 by its own Creature2 row" do
    ruins =
      Enum.filter(
        DesignedSpawns.for_world(990),
        &(&1.creature_id in ElderootCinematics.aftermath())
      )

    assert length(ruins) == 44

    assert ruins |> Enum.map(& &1.creature_id) |> Enum.uniq() |> Enum.sort() ==
             Enum.sort(ElderootCinematics.aftermath())

    # Corpses and the scorched keepers lie (StandState 9), the others stand.
    lying = for s <- ruins, %{stat_id: 12, value: 9} <- s.stat_overrides, do: s.creature_id

    assert Enum.sort(Enum.uniq(lying)) == [
             28_826,
             46_016,
             46_017,
             46_018,
             46_019,
             46_020,
             46_021,
             46_022,
             51_365
           ]
  end

  test "each ship starts its own route at its spot, and a ship far from every route circles" do
    for {x, z} <- [{-470.0, -3345.0}, {-575.0, -3262.0}, {-430.0, -3252.0}] do
      [first | rest] = route = ElderootRefugeAftermath.ship_route({x, -820.0, z})
      assert first == {x, -820.0, z}
      assert length(route) >= 8
      assert Enum.any?(rest, fn {_, y, _} -> y == -814.0 end)
    end

    assert length(ElderootRefugeAftermath.ship_route({0.0, -820.0, 0.0})) == 8
  end

  describe "in the zone" do
    setup do
      id = 72_980 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 990,
          instance_id: 854_000 + System.unique_integer([:positive]),
          scripts: [
            {:map, :all, ElderootCinematics, nil},
            {:creature, [46_754, 46_755, 46_756, 46_757, 36_051], ElderootRefugeAftermath, nil}
          ]
        )

      {:ok, id: id, zone: zone}
    end

    test "the ruins show once 8784 is achieved, after GC037, not during it", %{id: id, zone: zone} do
      ruins =
        Instance.creatures_in_range(zone, @camp, 60.0, true)
        |> Enum.filter(&(&1.entity.creature_id in ElderootCinematics.aftermath()))

      assert length(ruins) >= 30
      [corpse | _] = Enum.filter(ruins, &(&1.entity.creature_id == @corpse))
      [elderoot] = creatures_of(zone, @elderoot, @tree_at, 120.0)

      guid =
        enter(zone, connection(),
          id: id,
          position: {-370.0, -909.0, -3262.0},
          character: [level: 4, faction_id: 167]
        )

      hidden = fn -> Instance.hidden_units(zone, guid) end
      assert MapSet.member?(hidden.(), corpse.entity.guid), "a corpse before 8784"

      {:ok, _} = Instance.quest_command(zone, guid, {:add, 8784})
      Instance.entity_interact(zone, guid, elderoot.entity.guid)
      await_packet(:server_cinematic_notify, 5_000)
      await_packet(:server_cinematic_complete)

      # 8784 is achieved, GC037 plays: the ruins stay out of view.
      assert eventually(fn -> state(id, 8784) == 2 end, 3_000)
      assert MapSet.member?(hidden.(), corpse.entity.guid), "a corpse during GC037"

      # The client reports GC037 ended: the ruins are there, the corpse lying.
      Instance.cinematic_state(zone, guid, 3)
      assert eventually(fn -> not MapSet.member?(hidden.(), corpse.entity.guid) end, 3_000)
      assert Enum.all?(ruins, &(not MapSet.member?(hidden.(), &1.entity.guid)))

      assert {12, _, 9} =
               Enum.find(ServerEntityCreate.from_creature(corpse).stats, &(elem(&1, 0) == 12))
    end

    test "the fleeing settlers run about near where they stand, the ships fly", %{
      id: id,
      zone: zone
    } do
      # Creatures move while a player is about.
      enter(zone, connection(), id: id, position: @camp, character: [level: 4, faction_id: 167])

      [settler | _] =
        Instance.creatures_in_range(zone, @camp, 60.0, true)
        |> Enum.filter(&(&1.entity.creature_id == @fleeing))

      [ship | _] =
        Instance.creatures_in_range(zone, @camp, 200.0, true)
        |> Enum.filter(&(&1.entity.creature_id == @ship))

      home = settler.entity.position
      ship_at = ship.entity.position

      assert eventually(fn -> moved?(zone, settler, home, 0.5) end, 6_000),
             "the settler did not move"

      assert eventually(fn -> moved?(zone, ship, ship_at, 5.0) end, 6_000),
             "the ship did not move"

      {x, _, z} = position(zone, settler)
      {hx, _, hz} = home

      assert :math.sqrt((x - hx) ** 2 + (z - hz) ** 2) <=
               ElderootRefugeAftermath.panic_radius() + 1.0
    end
  end

  defp position(zone, c) do
    {x, y, z} = c.entity.position

    zone
    |> Instance.creatures_in_range({x, y, z}, 400.0, true)
    |> Enum.find(&(&1.entity.guid == c.entity.guid))
    |> then(& &1.entity.position)
  end

  defp moved?(zone, c, {x0, _, z0}, d) do
    {x, _, z} = position(zone, c)
    :math.sqrt((x - x0) ** 2 + (z - z0) ** 2) > d
  end

  defp state(id, quest), do: (MemoryStore.dump(id) |> get_in([:quests, quest]) || %{})[:state]
end
