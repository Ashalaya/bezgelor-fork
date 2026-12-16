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
  Review 8 held both pads off; they are on since #2078 and #2080 (the captured eggs round the landing).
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

  @pads ["squirg-cave:in", "squirg-cave:out"]
  @squirg_egg 24_352

  defp enter_at_rim(id) do
    zone = start_zone(world_id: @whitevale, instance_id: 850_000 + System.unique_integer([:positive]))
    guid = enter(zone, connection(), id: id, position: @rim, character: [level: 25], health: 10_000)
    collect_packets(200)
    {zone, guid}
  end

  describe "#2078, #2080: the pads are on" do
    test "the landing stands among the captured Squirg Eggs, on the cave's tunnel, not over the geyser's shaft" do
      # Review 8 held the pair off: the landing 20738 stands 50 m above the cave-floor geyser 35163. The eggs the
      # egg steps (5536, 5723) squash stand round the landing at its height, so the tunnel's floor is there.
      {:ok, spawns} = BezgelorData.Store.get_creature_spawns(@whitevale)
      {lx, ly, lz} = @cave_landing

      near =
        for %{creature_id: @squirg_egg, position: p} <- spawns.creature_spawns,
            {x, y, z} = pos(p),
            :math.sqrt((x - lx) ** 2 + (z - lz) ** 2) <= 13.0,
            do: y - ly

      assert length(near) >= 10
      assert Enum.all?(near, &(abs(&1) < 5.0)), "egg heights off the landing: #{inspect(near)}"
    end

    test "falling into the pit moves the player in with no switch, and both pads are live", %{id: id} do
      {zone, guid} = enter_at_rim(id)
      # (a first position on the rim arms the pads)
      Instance.player_moved(zone, guid, {3786.0, -974.0, -30.0}, nil)
      Instance.player_moved(zone, guid, @on_the_side, nil)
      Instance.player_moved(zone, guid, @in_the_pit, nil)
      assert_receive {:teleport_to, location}, 3_000
      assert close?(location.position, @cave_landing, 0.01)

      for pad <- @pads, do: refute(Teleporters.held_off?(Teleporters.get(pad)), pad)
      assert Enum.sort(for p <- Teleporters.live(@whitevale), p.id in @pads, do: p.id) == @pads
    end

    test "the fall into the pit costs nothing: the step that fires the pad exempts the landing after it" do
      # Owner's test of 1.2.4, T-SQUIRG: "I did get damaged and die on the way down a couple of times". The vm1 log
      # has the 45 m fall into the pit taking 44 000 of 50 000 health, and a later one killing: the pad fires
      # (`Teleporters.step/3`), the carry arrives a moment after, and the landing is counted in between.
      guid = 7
      ground = fn _x, _z -> -1018.9 end
      entity = %BezgelorCore.Entity{guid: guid, type: :player, health: 50_000, max_health: 58_600, level: 50}
      state = %{zone_id: @whitevale, entities: %{guid => entity}, player_info: %{guid => %{teleporters: MapSet.new()}}}
      hit = fn state, _guid, amount -> send(self(), {:fall_cost, amount}) && state end

      # Down the funnel at 40 m/s from the rim to its floor, 100 ms a step.
      steps = for i <- 0..11, do: {3797.0, -975.0 - min(i * 4.0, 43.9), -32.0}
      pads = Teleporters.for_world(@whitevale)
      assert Enum.any?(steps, &(Teleporters.inside(pads, &1) != []))

      descend = fn state, exempt? ->
        steps
        |> Enum.with_index()
        |> Enum.reduce(state, fn {position, i}, acc ->
          acc = if exempt?, do: BezgelorWorld.Zone.TeleporterHooks.fall_exempt(acc, guid, position), else: acc
          BezgelorWorld.Zone.FallDamage.moved(acc, guid, position, 1_000 + i * 100, ground, hit)
        end)
      end

      # The control: with no pad in the way the same descent is a fall that costs health.
      descend.(%{state | zone_id: 1}, false)
      assert_received {:fall_cost, cost}
      assert cost > 0

      descend.(state, true)
      refute_received {:fall_cost, _}
    end

    test "a record marked default_off is still held off until teleporters_on names it" do
      pad = %{id: "test-pad:in", default_off: true}
      assert Teleporters.held_off?(pad)
      assert Teleporters.held_off?(%{pad | id: "test-pad:in@marker"})
      Application.put_env(:bezgelor_world, :teleporters_on, ["test-pad:in"])
      on_exit(fn -> Application.delete_env(:bezgelor_world, :teleporters_on) end)
      refute Teleporters.held_off?(pad)
      refute Teleporters.held_off?(%{pad | id: "test-pad:in@marker"})
      refute Teleporters.held_off?(%{id: "other:in"})
    end
  end

  defp pos({x, y, z}), do: {x * 1.0, y * 1.0, z * 1.0}
  defp pos([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}

  describe "reports 476, 663, 1850, 1853: the way into the Squirg Cave" do
    test "falling into the pit carries the player into the cave, onto WorldZone 1283's exit marker", %{id: id} do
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

    test "the other pads of the world are live as before" do
      assert Enum.any?(Teleporters.live(@whitevale), &(&1.id == "wl20384-wl37190:in"))
    end
  end
end
