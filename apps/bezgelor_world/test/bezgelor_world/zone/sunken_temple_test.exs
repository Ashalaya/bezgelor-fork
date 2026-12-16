defmodule BezgelorWorld.Zone.SunkenTempleTest do
  @moduledoc """
  "The Sunken Temple" (6794, Ellevar), issue 1029: the underwater door stays shut and there is no Eldan Terminal to use.

  Every step of 6794 is done in the Water Temple (WorldZone 402), which stands under the hill beside Lake Larallen, at the
  height of the lake bed. Its directions (QuestDirection 2212 to 2216) send a player anywhere else to WorldLocation2 24552,
  at the Eldan Door (Creature2 31358) on the lake bed. The client's map puts a portal (prop 1608899,
  instance_portal_flat_GRY.m3) in that door's frame, where the capture's "MicroEntrance - watertemple entrance FX"
  (31863) stands, and no tunnel behind it: the temple is a building 100 m under the hill. The temple's exit marker
  (WorldZone 402 worldLocation2IdExit) is WorldLocation2 24295, beside the "Drain Exit from micro" pad (31719).

  The door was never spawned, so the client drew its shut prop (1307635), and nothing carried a player from the portal
  into the temple. Designed (docs/design/designed-values.md, "The Water Temple's way in"): the door stands open, the
  portal carries a player to 24295, and the drain carries a player back to 24552.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @ellevar 22
  @quest 6794
  @door 31_358
  @door_at {-2649.13, -863.3354, -3146.78}
  @door_prop 1_307_635
  @terminal 31_372
  @terminal_at {-2512.9, -860.2, -2900.5}
  # In the lake in front of the door, then in the portal in the door's frame (prop 1608899).
  @in_the_lake {-2650.9, -858.1, -3161.0}
  @nearer {-2650.3, -858.1, -3156.0}
  @in_the_portal {-2648.986, -858.142, -3146.133}
  # The Drain Exit pad inside (31719).
  @drain {-2526.502, -861.0123, -2947.482}

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {:ok, id: id}
  end

  defp close?({x, y, z}, {a, b, c}, tol),
    do: abs(x - a) < tol and abs(y - b) < tol and abs(z - c) < tol

  defp zone,
    do: start_zone(world_id: @ellevar, instance_id: 852_000 + System.unique_integer([:positive]))

  test "the Eldan Door stands open on its prop" do
    zone = zone()
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @door, @door_at, 2.0)
    assert Instance.get_creature(zone, guid)[:door_open] == true
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == @door_prop
  end

  test "entering the doorway carries the player into the temple, where the Eldan Terminal can be used",
       %{id: id} do
    zone = zone()

    guid =
      enter(zone, connection(),
        id: id,
        position: @in_the_lake,
        character: [level: 10, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)

    # Swimming up to the door does nothing; the portal carries the player to the temple's exit marker.
    Instance.player_moved(zone, guid, @nearer, nil)
    _ = Instance.info(zone)
    refute_received {:teleport_to, _}

    Instance.player_moved(zone, guid, @in_the_portal, nil)
    assert_receive {:teleport_to, location}, 3_000
    assert {:ok, inside} = Teleport.world_location(24_295)
    assert location.world_id == @ellevar
    assert close?(location.position, inside.position, 0.01)

    # The terminal stands in the temple with the landing, and using it counts the quest's first step.
    assert [%{entity: %{guid: terminal}}] = creatures_of(zone, @terminal, @terminal_at, 2.0)
    {x, y, z} = location.position
    {tx, ty, tz} = @terminal_at
    assert :math.sqrt((x - tx) * (x - tx) + (y - ty) * (y - ty) + (z - tz) * (z - tz)) < 60.0

    Instance.player_moved(zone, guid, @terminal_at, nil)
    Instance.activate_unit(zone, guid, terminal, :cast, 1)
    Process.sleep(2_400)
    _ = Instance.info(zone)

    assert eventually(
             fn ->
               match?(
                 %{objectives: [1 | _]},
                 id |> MemoryStore.dump() |> get_in([:quests, @quest])
               )
             end,
             3_000
           )
  end

  test "the drain carries the player back out to the door" do
    pads = Teleporters.for_world(@ellevar)
    assert [%{id: "water-temple:out"} = out] = Teleporters.inside(pads, @drain)
    assert {:ok, door} = Teleport.world_location(24_552)
    assert close?(out.to.position, door.position, 0.01)
    # Each landing stands in the other pad, which an arrival does not fire (`Teleporters.step/3`).
    assert [%{id: "water-temple:in"} = into] = Teleporters.inside(pads, out.to.position)
    assert [%{id: "water-temple:out"}] = Teleporters.inside(pads, into.to.position)

    assert Enum.all?(
             [into, out],
             &(&1.quests == [6785, @quest] and not Teleporters.held_off?(&1))
           )
  end
end
