defmodule BezgelorWorld.Zone.NewImperialMuseumTest do
  @moduledoc """
  Reports 1671, 713, 1068, 1173 and 1721: the teleporter "To the New Imperial Museum of Illium" at Spaceport Alpha
  (Creature2 62464) asked "are you sure?" and then did nothing ("i try to port to the Museum but nothing is happen",
  report 1671, beside the unit with "The Leg Bone of Shala-Boog" 9129 achieved; "Popup for confirmation shows, but
  upon accepting, nothing happens", report 1721), and the museum had nobody to hand the relic quests in to.

  Client data: the unit's activate spell (Spell4 72251, a yes/no) has an Activate effect only, so the destination is
  ours. WorldZone 4380 (The New Imperial Museum of Illium) exits at WorldLocation2 46315; the client's markers come in
  two pairs, the unit's own spot at the spaceport (46316, where 62464 is captured, tilted as the capture is) with a
  level marker 6 m from it (46314), and in the museum the zone's exit marker (46315, tilted the same way) with a level
  marker 4 m from it (46311). The way in lands on 46311; the way out, the museum's unit "To Spaceport Alpha (From
  Museum)" (62465, Spell4 72252, never captured), stands on 46315 and lands on 46314.

  The museum has no captured spawns. Artemis Zin (53616, the receiver of all eight relic quests), the Leg Bone of
  Shala-Boog Display (53703, objective 16488) and the way-out unit are designed spawns on the quests' own museum
  markers (42141, the hand-in of every relic quest, QuestDirection 2158; 42208, objective 16488's, QuestDirection 2162;
  46315). The switch `config :bezgelor_world, museum_spawns: false` takes out Artemis Zin and the display only: the
  way in and the way out stay, so nobody is left in the museum with no way back.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.{DesignedSpawns, ObjectiveTeleports}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @dominion 166
  # The museum floor's height, measured in the game (see the Artemis test below).
  @museum_floor_y -1033.205
  # Beside the spaceport unit (62464 at -3485.6, -883.5, -840.9), 2.1 m from it, as the player of report 1671 stood.
  @spaceport {-3487.5, -883.6, -840.0}

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0),
           "no Creature2 #{creature_id} within 30 m of #{inspect(near)}"

    creature.entity.guid
  end

  # ClientActivateUnitCast; the yes/no activate spell answered yes as the client's window would.
  defp use_unit(zone, creature_id, at, id, level, faction) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: level, faction_id: faction],
        health: 10_000
      )

    collect_packets(200)
    target = unit(zone, creature_id, at)

    Instance.activate_unit(zone, guid, target, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> flunk("no spell start")
    end

    target
  end

  defp world_22,
    do: start_zone(world_id: 22, instance_id: 830_000 + System.unique_integer([:positive]))

  test "the spaceport's museum teleporter carries the player into the museum (reports 1671, 1721)",
       %{id: id} do
    # The reporter's state: The Leg Bone of Shala-Boog achieved, to hand in at the museum.
    MemoryStore.save_quest(id, %{id: 9129, state: 2, flags: 2, objectives: [1], reset: nil})

    use_unit(world_22(), 62_464, @spaceport, id, 15, @dominion)

    assert_receive {:teleport_to, location}, 6_000
    assert {:ok, inside} = Teleport.world_location(46_311)
    assert location.world_id == 22
    assert location.position == inside.position
    # 4 m from the museum's exit marker (WorldZone 4380's worldLocation2IdExit).
    assert {:ok, exit} = Teleport.world_location(46_315)
    assert dist(location.position, exit.position) < 5.0
  end

  test "the museum's way out stands on the zone's exit marker and leads back to the spaceport", %{
    id: id
  } do
    assert {:ok, exit} = Teleport.world_location(46_315)
    assert {:ok, inside} = Teleport.world_location(46_311)

    use_unit(world_22(), 62_465, inside.position, id, 15, @dominion)

    assert_receive {:teleport_to, location}, 6_000
    assert {:ok, spaceport} = Teleport.world_location(46_314)
    assert location.world_id == 22
    assert location.position == spaceport.position
    # beside the unit that led in
    assert dist(location.position, {-3485.6, -883.5, -840.9}) < 7.0
    assert ObjectiveTeleports.exit_unit(62_465, nil)
    _ = exit
  end

  test "Artemis Zin stands at the relic quests' hand-in in the museum, the bone display at its objective's marker" do
    zone = world_22()
    assert {:ok, hand_in} = Teleport.world_location(42_141)
    assert {:ok, display} = Teleport.world_location(42_208)

    # (she stands 2.2 m under the hand-in marker's height, on the floor: the range takes that in)
    assert [zin | _] = creatures_of(zone, 53_616, hand_in.position, 3.0),
           "no Artemis Zin (53616) at the hand-in marker 42141"

    # She stands on the museum floor, on the hand-in marker's spot (WorldLocation2 42141). The floor is measured
    # in the game (@museum_floor_y): a character stood beside her and its saved position read -1033.205 (vm1,
    # 2026-12-09 05:59:32 UTC); the owner confirmed she stood 0.9 m above it at the client rows' -1032.306 (case T6).
    {zx, zy, zz} = zin.entity.position
    {hx, _, hz} = hand_in.position

    assert abs(zy - @museum_floor_y) < 0.01,
           "Artemis Zin floats: y #{zy}, the museum floor is y #{@museum_floor_y}"

    assert abs(zx - hx) < 0.01 and abs(zz - hz) < 0.01

    assert [_ | _] = creatures_of(zone, 53_703, display.position, 2.0),
           "no Leg Bone of Shala-Boog Display (53703) at objective 16488's marker 42208"

    assert {:ok, exit} = Teleport.world_location(46_315)
    assert [_ | _] = creatures_of(zone, 62_465, exit.position, 2.0)
  end

  test "the switch museum_spawns: false leaves Artemis Zin and the display out, never the way out" do
    # In the museum: within 3 m of the markers they stand on (42141, 42208, 46315); Artemis is 2.2 m under 42141.
    in_museum = fn ->
      for s <- DesignedSpawns.for_world(22),
          {creature, marker} <- [{53_616, 42_141}, {53_703, 42_208}, {62_465, 46_315}],
          s.creature_id == creature,
          {:ok, %{position: at}} = Teleport.world_location(marker),
          dist(s.position, at) < 3.0,
          do: creature
    end

    # Every copy of the receiver and the display in world 22, the generator's own guesses beside their quest
    # givers (designed_spawns.json) included.
    copies = fn ->
      for s <- DesignedSpawns.for_world(22), s.creature_id in [53_616, 53_703], do: s.position
    end

    assert Enum.sort(in_museum.()) == [53_616, 53_703, 62_465]
    before = copies.()

    Application.put_env(:bezgelor_world, :museum_spawns, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :museum_spawns) end)

    # The way out (62465) stays with the way in (62464's move, not switched), so the switch strands nobody.
    assert in_museum.() == [62_465]

    # Controls: the generator's placements of the same creatures and the other hand-written units (Camp Icefury's
    # Dominion fighter, 50464) are not switched.
    assert length(copies.()) == length(before) - 2 and copies.() != []
    assert MapSet.member?(DesignedSpawns.creature_ids(426), 50_464)
  end

  # Reports 2103, 2119, 2144, 2145 (Warhammer of Ugreth Foe-Breaker 9143, Megadroid Positronic Chip 9139): the
  # museum's donation pedestals of the relic quests whose objective has no map marker. Their units were guessed
  # beside the quest giver (level 22 and below), 1.7 km from the museum for the Warhammer and in the Exile world
  # for the Chip, so the player stood on the marker with nothing to use. Each stands on its objective's QuestDirection
  # marker in the museum (the client's direction arrow): Stormseeker Tech-Tome 9092 (objective 16485, WorldLocation2
  # 42140), Warhammer 9143 (16499, 42356), Megadroid Positronic Chip 9139 (16493, 42307).
  test "the relic pedestals of the museum stand at their objectives' museum markers (reports 2103, 2119, 2144, 2145)" do
    for {creature, marker} <- [{53_610, 42_140}, {53_834, 42_356}, {53_813, 42_307}] do
      assert {:ok, %{position: at}} = Teleport.world_location(marker)

      near? = fn s -> s.creature_id == creature and dist(s.position, at) < 2.0 end

      assert [pedestal | _] = Enum.filter(DesignedSpawns.for_world(22), near?),
             "no pedestal #{creature} within 2 m of WorldLocation2 #{marker} in the museum (world 22)"

      # The pedestal stands on the museum floor, as Artemis Zin does (@museum_floor_y), not at the marker's height.
      [_, y, _] = pedestal.position

      assert abs(y - @museum_floor_y) < 0.01,
             "pedestal #{creature} floats: y #{y}, the museum floor is y #{@museum_floor_y}"
    end

    # The Chip's first copy, guessed beside its giver in the Exile world (51), is gone.
    refute Enum.any?(DesignedSpawns.for_world(51), &(&1.creature_id == 53_813)),
           "the Megadroid Positronic Chip display (53813) still stands in world 51, beside its giver"

    # The Leg Bone display (9129) has its museum unit in designed_scenery.json; the generator's guessed copy beside its
    # giver (about 1.3 km away) is not a second unit.
    assert [_] = Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == 53_703)),
           "the Leg Bone of Shala-Boog Display (53703) stands more than once in world 22"
  end

  # Control: the exits for anyone that 1.1.4 made (First Strike Mine's tunnel, Levian Bay's controls) are unchanged.
  test "the other exit units keep their landings" do
    for {unit, landing} <- [{69_892, 49_555}, {46_980, 24_957}] do
      assert {:ok, %{position: at}} = Teleport.world_location(landing)
      assert %{quest: nil, to: %{position: ^at}} = ObjectiveTeleports.exit_unit(unit, nil)
    end
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp dist([ax, ay, az], b), do: dist({ax, ay, az}, b)
end
