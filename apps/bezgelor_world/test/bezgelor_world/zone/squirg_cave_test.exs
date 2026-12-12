defmodule BezgelorWorld.Zone.SquirgCaveTest do
  @moduledoc """
  The Squirg Cave (WorldZone 1283, Whitevale): reports 476, 663, 1850 ("If You Can't Beat Them, Blow Them Up" 5719: "I
  jumped down the hole", "the zone is a teleport and it's not hooked up", "you are supposed to jump into the pit and it is an
  instanced cave") and 1853 ("Walking on Eggshells" 5723: "There is an instance at this location that you can't enter to
  squash the eggs"). Production (read only, 2026-12-08): 5719 5 holders, 5532 (its Exile twin) 2, 5723 12, no completion
  of any.

  The client data: 8529 / 8273 "Find the entrance to the Squirg Cave" is an EnterArea of WorldLocation2 17770 (3798.0,
  -1004.7, -33.5), radius 31.5: the pit in Outbreak Fen, its centre 31 m below the ground round it. 8530 / 8417 "Find the
  source of the squirg eggs in the Squirg Cave", 8531 / 8274 and the egg steps 8538 / 8282 have WorldLocation2 17938 in
  WorldZone 1283, a pocket of world 51 600 m away (QuestDirection 60: [zone 1283: 17938], [any: 17770]). WorldZone 1283's
  exit marker, WorldLocation2 20738, is the landing inside (as the teleporter generator reads zone exits). The capture has a
  Water Geyser "Squirg Cave Exit" (Creature2 35163) at the cave's floor under 20738 and another at the pit's bottom. Nothing
  moved a player who jumped in.

  Designed (switch `config :bezgelor_world, :teleporters_off, ["squirg-cave:in", "squirg-cave:out"]`): the terrain is a
  funnel from the rim (about -975) down to -1019 at the centre, where the pit's geyser stands; reaching the funnel's floor
  carries the player to 20738, and 20738 is the pad inside (the exit marker, as the teleporter generator reads it), which
  carries the player out to the pit's rim, where the reporters stood (the pit's bottom would be the way in again).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @whitevale 51
  # On the ground at the pit's rim, where the player of report 476 stood (terrain -974.2); on the funnel's side 8 m from
  # the centre (terrain -978.2); on the funnel's floor beside the pit's geyser (terrain -1018.9 at the centre).
  @rim {3784.8, -974.1, -35.3}
  @on_the_side {3805.95, -978.2, -33.46}
  @in_the_pit {3797.0, -1018.5, -32.0}
  # WorldLocation2 20738, WorldZone 1283's exit marker: the landing inside and the pad out.
  @cave_landing {3791.77, -1031.093, 574.753}

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 5723, state: 1, flags: 2, objectives: [0], reset: nil})
    {:ok, id: id}
  end

  defp close?({x, y, z}, {a, b, c}, tol), do: abs(x - a) < tol and abs(y - b) < tol and abs(z - c) < tol

  # Both pads are off by default (review 8: the landing stands 50 m above the cave floor; the owner picks the way out):
  # `config :bezgelor_world, :teleporters_on, ["squirg-cave:in", "squirg-cave:out"]` turns them on.
  @pads ["squirg-cave:in", "squirg-cave:out"]
  defp pads_on do
    Application.put_env(:bezgelor_world, :teleporters_on, @pads)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :teleporters_on) end)
  end

  defp enter_at_rim(id) do
    zone = start_zone(world_id: @whitevale, instance_id: 850_000 + System.unique_integer([:positive]))
    guid = enter(zone, connection(), id: id, position: @rim, character: [level: 25], health: 10_000)
    collect_packets(200)
    {zone, guid}
  end

  describe "review 8: both pads off by default" do
    test "by default the two records are held off and falling into the pit moves nobody", %{id: id} do
      {zone, guid} = enter_at_rim(id)
      # (a first position on the rim arms the pads, as in the switched-on test below)
      Instance.player_moved(zone, guid, {3786.0, -974.0, -30.0}, nil)
      Instance.player_moved(zone, guid, @on_the_side, nil)
      Instance.player_moved(zone, guid, @in_the_pit, nil)
      _ = Instance.info(zone)
      refute_receive {:teleport_to, _}, 1_500

      for pad <- @pads, do: assert(Teleporters.held_off?(Teleporters.get(pad)), pad)
      assert Teleporters.live(@whitevale) |> Enum.filter(&(&1.id in @pads)) == []
      refute Teleporters.held_off?(Teleporters.get("wl20384-wl37190:in"))
    end

    test "teleporters_on turns on only the pads it names, and only pads the data holds off" do
      pads_on()
      assert Enum.sort(for p <- Teleporters.live(@whitevale), p.id in @pads, do: p.id) == @pads
      # A pad the data does not hold off is not governed by teleporters_on (the other switch, teleporters_off, of
      # fix/rpt-falkrin-return is never read here, so turning these on cannot turn its default-off pad on).
      Application.put_env(:bezgelor_world, :teleporters_on, ["wl20384-wl37190:in"])
      refute Enum.any?(Teleporters.live(@whitevale), &(&1.id in @pads))
      assert Application.get_env(:bezgelor_world, :teleporters_off) == nil
    end
  end

  describe "reports 476, 663, 1850, 1853: the way into the Squirg Cave" do
    test "switched on: falling into the pit carries the player into the cave, onto WorldZone 1283's exit marker", %{id: id} do
      pads_on()
      {zone, guid} = enter_at_rim(id)

      # Walking round the rim, or down the funnel's side, does nothing.
      Instance.player_moved(zone, guid, {3786.0, -974.0, -30.0}, nil)
      Instance.player_moved(zone, guid, @on_the_side, nil)
      _ = Instance.info(zone)
      refute_received {:teleport_to, _}

      Instance.player_moved(zone, guid, @in_the_pit, nil)
      assert_receive {:teleport_to, location}, 3_000
      assert {:ok, inside} = Teleport.world_location(20_738)
      assert location.world_id == @whitevale
      assert close?(location.position, inside.position, 0.01)
    end

    test "the landing inside is the pad out: it carries the player to the rim, outside the way in" do
      pads = Teleporters.for_world(@whitevale)
      assert [%{id: "squirg-cave:out"} = out] = Teleporters.inside(pads, @cave_landing)
      assert close?(out.to.position, @rim, 0.01)
      assert Teleporters.inside(pads, out.to.position) == []
      assert [%{id: "squirg-cave:in"} = into] = Teleporters.inside(pads, @in_the_pit)
      assert into.to_marker == 20_738 and into.from_marker == 17_770
      assert Enum.sort(into.quests) == [5532, 5536, 5719, 5723]
      # A player arriving inside stands in the pad out, which an arrival does not fire (`Teleporters.step/3`).
      assert [%{id: "squirg-cave:out"}] = Teleporters.inside(pads, into.to.position)
      {nil, state} = Teleporters.step(pads, into.to.position, nil)
      assert {nil, _} = Teleporters.step(pads, {3792.5, -1031.1, 575.5}, state)
    end
  end

  describe "controls" do
    test "the rim and the fen round the pit are no trigger; the other pads of the world are unchanged" do
      pads = Teleporters.for_world(@whitevale)
      assert Teleporters.inside(pads, @rim) == []
      assert Teleporters.inside(pads, @on_the_side) == []
      assert Teleporters.inside(pads, {3810.3, -974.3, -31.0}) == []
      assert Enum.any?(pads, &(&1.id == "wl20384-wl37190:in"))
    end

    test "switched on, the other pads of the world are live as before" do
      pads_on()
      assert Enum.any?(Teleporters.live(@whitevale), &(&1.id == "wl20384-wl37190:in"))
    end
  end
end
