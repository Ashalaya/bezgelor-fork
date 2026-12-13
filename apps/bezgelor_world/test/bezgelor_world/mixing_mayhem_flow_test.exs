defmodule BezgelorWorld.MixingMayhemFlowTest do
  @moduledoc """
  "Mixing Mayhem", the Shade's Eve quest of both factions (Exile 9586, Thayd; Dominion 9587, Illium), done end
  to end with the units the world spawns (release 1.2.1 client test, #1058).

  What the testers saw:

    * Lyratha Pricklethorn, the Festive Drinks Menu, Doctor Pryzraka and the Holotable beside him floated about
      a meter in the air in Shindig Hollow: the capture stands them on a festival deck (y -835.35) that the
      client's world does not have; the ground there is -838.4 to -838.7 (the player of report 1307 stood at
      -838.4 beside the drink). They stand on the terrain.
    * The Dominion quest had nothing to do: its three gather steps (18317-18319) and its taste test (18320) have
      their markers in Auroria (world 22), where none of the creatures 63430, 63745, 63746 or 63439 had a spawn
      (the capture's are Shindig Hollow's, world 51), and its giver, Bloodshaman Zaari (63141), stood nowhere.
    * `/c tp next 9587` took the player to the first step's marker, where nothing was.

  The units of each quest must be enough to finish it: every objective has its count of units of its targets
  inside its marker areas, and using them advances the quest to Achieved.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Terrain}
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.TeleportShortcuts
  alias BezgelorWorld.Zone.Creatures

  @tolerance 0.5
  # The client's activation reach of these units (Creature2 activateSpellMaxRange, 5 m).
  @reach 5.0

  @exile 9586
  @dominion 9587
  @thayd 51
  @auroria 22

  # Doctor Pryzraka, Lyratha Pricklethorn, the Festive Drinks Menu, the Holotable, Eroad, the Jack Shade Hat.
  @shindig_group [62_909, 63_140, 68_354, 63_321, 68_032, 68_033]
  # The Festive Mystery Drink 63439 and Bloodshaman Zaari 63141.
  @drink 63_439
  @zaari 63_141

  defp defs(world) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    defs
  end

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  # Marker areas are read on the ground plane: a marker may stand over or under the terrain its unit stands on.
  defp flat([x1, _, z1], [x2, _, z2]), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp marker(id) do
    {:ok, w} = Store.get(:world_locations, id)
    {[w.position0, w.position1, w.position2], w.radius, w.worldId}
  end

  # The units of the world that using advances `objective`, standing inside one of its marker areas.
  defp units_for(world, objective) do
    markers = for id <- Map.get(objective, :locations, []), do: marker(id)

    for d <- defs(world),
        ObjectiveRules.matches?(objective, {:activate, d.creature_id}, MapSet.new(Relations.target_groups(d.creature_id))),
        Enum.any?(markers, fn {center, radius, w} -> w == world and flat(d.position, center) <= radius + 1.0 end),
        do: d
  end

  # Use every unit once, in the order of the quest's objectives, until nothing moves: the quest as a player does it.
  defp play(log, quest_id, world) do
    {:ok, info} = Info.get(quest_id)
    {:ok, log, _} = QuestLog.add(log, info)

    Enum.reduce(info.objectives |> Enum.with_index(), log, fn {o, _i}, log ->
      Enum.reduce(units_for(world, o), log, fn unit, log ->
        match = fn _qid, obj -> ObjectiveRules.matches?(obj, {:activate, unit.creature_id}, MapSet.new(Relations.target_groups(unit.creature_id))) end
        {:ok, log, _} = QuestLog.objective_update_by_unit(log, match, 1, {:unit, unit.position})
        log
      end)
    end)
  end

  describe "Shindig Hollow's festival group (Exile 9586)" do
    @describetag :terrain

    test "stands on the ground, not on the deck the client does not have" do
      spawns = for d <- defs(@thayd), d.creature_id in @shindig_group, d.position |> Enum.at(1) > -839.0, do: d

      assert Enum.map(spawns, & &1.creature_id) |> Enum.sort() == Enum.sort(@shindig_group)

      off =
        for %{creature_id: id, position: [x, y, z]} <- spawns,
            ground = Terrain.height_at(@thayd, x, z),
            abs(y - ground) > @tolerance,
            do: {id, Float.round(y, 2), Float.round(ground, 2)}

      assert off == [], "units off the ground (creature, y, terrain): #{inspect(off)}"
    end

    test "the Festive Mystery Drink stands on the ground too, within reach of a player there" do
      assert [drink] = for(d <- defs(@thayd), d.creature_id == @drink, do: d)
      [x, y, z] = drink.position
      assert_in_delta y, Terrain.height_at(@thayd, x, z), @tolerance
      # The player of report 1307 stood at 3702.9 -838.4 -1647.5.
      assert dist(drink.position, [3702.9, -838.4, -1647.5]) < @reach
    end
  end

  describe "Exile 9586 done with the units of Thayd" do
    test "every step has its units, and using them achieves the quest" do
      log = play(QuestLog.new(), @exile, @thayd)
      assert QuestLog.quest_state(log, @exile) == QuestLog.state(:achieved)
    end
  end

  describe "Dominion 9587 done with the units of Auroria" do
    test "the giver stands where the quest's receiver location is" do
      assert [zaari] = for(d <- defs(@auroria), d.creature_id == @zaari, do: d)
      {center, _radius, @auroria} = marker(46_893)
      assert dist(zaari.position, center) < 10.0
    end

    test "every gather step has its count of units inside its markers" do
      {:ok, info} = Info.get(@dominion)

      for o <- info.objectives, o.type == 32 do
        assert length(units_for(@auroria, o)) >= o.count,
               "objective #{o.id} (count #{o.count}) has #{length(units_for(@auroria, o))} units in world #{@auroria}"
      end
    end

    test "the taste test has its drink at the Parade Grounds" do
      {center, _radius, @auroria} = marker(46_901)
      assert [drink] = for(d <- defs(@auroria), d.creature_id == @drink, do: d)
      assert dist(drink.position, center) < @reach
    end

    @tag :terrain
    test "the units stand on the ground" do
      ids = [63_430, 63_745, 63_746, @drink]

      off =
        for %{creature_id: id, position: [x, y, z]} <- defs(@auroria),
            id in ids,
            ground = Terrain.height_at(@auroria, x, z),
            abs(y - ground) > @tolerance,
            do: {id, Float.round(y, 2), Float.round(ground, 2)}

      assert off == [], "units off the ground (creature, y, terrain): #{inspect(off)}"
    end

    test "using the units achieves the quest" do
      log = play(QuestLog.new(), @dominion, @auroria)
      assert QuestLog.quest_state(log, @dominion) == QuestLog.state(:achieved)
    end

    test "/c tp next takes the player to a unit of the first step" do
      {:ok, info} = Info.get(@dominion)
      {:ok, log, _} = QuestLog.add(QuestLog.new(), info)
      session = %{world_id: @auroria, entity: %{position: {-3000.0, -890.0, -1000.0}}}
      snap = {:ok, %{log: log, position: {-3000.0, -890.0, -1000.0}, world_id: @auroria}}

      assert {:go, location, _text, _} = TeleportShortcuts.run(["next", Integer.to_string(@dominion)], session, snapshot: snap)
      assert location.world_id == @auroria

      first = hd(info.objectives)
      {x, y, z} = location.position

      assert Enum.any?(units_for(@auroria, first), fn u -> dist(u.position, [x, y, z]) <= @reach end),
             "no unit of objective #{first.id} within #{@reach} m of #{inspect(location.position)}"
    end
  end
end
