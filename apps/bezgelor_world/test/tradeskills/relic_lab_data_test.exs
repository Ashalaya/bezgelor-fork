defmodule BezgelorWorld.Tradeskills.RelicLabDataTest do
  @moduledoc """
  The Omni-Plasm Laboratories' data and rules without a zone: the five laboratories, one per relic
  tier (`relic_labs.json`, `instances/omniplasm-lab-*.json`), their nodes and health steps, the
  laboratory being a solo instance, and its timer and send-off (`BezgelorWorld.Scripts.RelicLab`).
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.RelicLab
  alias BezgelorWorld.Zone.RelicLabs

  @standard_lab 3_262
  # World, the laboratory's plain node and its active node, by tier.
  @labs %{
    1 => {3_262, 68_954, 68_975},
    2 => {3_284, 69_458, 69_459},
    3 => {3_300, 69_460, 69_461},
    4 => {3_301, 69_462, 69_463},
    5 => {3_302, 69_467, 69_469}
  }

  describe "the laboratories" do
    test "one per relic tier, each a solo instance with its one start" do
      assert Enum.sort(Enum.map(RelicLabs.labs(), & &1.tier)) == [1, 2, 3, 4, 5]

      for {tier, {world, _plain, _active}} <- @labs do
        assert %{world_id: ^world, world_zone_id: 4_701, starts: [start]} =
                 RelicLabs.lab_for_tier(tier)

        assert RelicLabs.lab_world?(world)
        assert Rules.kind(world) == :micro, "world #{world}"
        assert Rules.solo?(world), "world #{world}"

        doc = BezgelorData.Instances.for_world(world)
        assert BezgelorData.Instances.validate(doc) == [], "world #{world}"

        assert [%{"world_location_id" => ^start}] =
                 for(e <- doc["entrances"], e["kind"] == "start", do: e)
      end

      refute RelicLabs.lab_world?(51)
      # The Frosted Kinetic node of Arcterra has no laboratory.
      assert RelicLabs.lab_for_tier(nil) == nil
    end

    test "hold their tier's plain and active nodes, the plain ones with a health step" do
      for {_tier, {world, plain, active}} <- @labs do
        assert Enum.sort(RelicLabs.node_ids(world)) == Enum.sort([plain, active]),
               "world #{world}"

        spawns = BezgelorWorld.DesignedSpawns.for_world(world)
        plains = for s <- spawns, s.creature_id == plain, do: s
        actives = for s <- spawns, s.creature_id == active, do: s
        assert length(plains) >= 25, "world #{world}: #{length(plains)} plain nodes"
        assert length(actives) >= 5, "world #{world}: #{length(actives)} active nodes"

        # The plain node drops its chunks while it is mined and starts at its size (2 to 5 steps).
        step = BezgelorData.NodeHealthSteps.step(plain)
        assert is_integer(step), "node #{plain}"

        for s <- plains do
          health = Enum.find_value(s.stat_overrides, &(&1.stat_id == 0 && &1.value))

          assert BezgelorData.NodeHealthSteps.multiple(plain, health) in 2..5,
                 "node #{plain}: health #{health}"
        end
      end
    end
  end

  describe "the probe and its teleporter" do
    test "a probe of a tier without a laboratory opens nothing" do
      state = %{zone_creatures: :untouched}
      probe = %BezgelorCore.Entity{guid: 9, position: {0.0, 0.0, 0.0}}

      assert RelicLabs.probe_killed(state, 1, probe, %{relic_probe: %{gatherer: 1, tier: nil}}) ==
               state

      assert RelicLabs.probe_killed(state, 1, probe, %{creature_id: 1}) == state
    end

    test "opens for the node's gatherer while they are in the zone, else for the killer" do
      probe = %{gatherer: 1, at: [0.0, 0.0, 0.0], tier: 1}
      assert RelicLabs.finder(%{player_info: %{1 => %{}, 2 => %{}}}, 2, probe) == 1
      assert RelicLabs.finder(%{player_info: %{2 => %{}}}, 2, probe) == 2
    end
  end

  describe "the laboratory's timer" do
    defp ctx(state), do: %Context{world_id: @standard_lab, state: state}

    test "the first player gets Hazard 252's bar and starts the countdown" do
      player = %{type: :player, guid: 7, name: "Hunter"}
      {actions, state} = RelicLab.on_add_to_map(player, ctx(%{left: nil, run: 0}))

      assert state.left == RelicLab.seconds()
      assert {:timer, :tick, 1_000, 1} in actions

      assert [%{hazard_id: 252, type: 4}] =
               Enum.find_value(actions, fn
                 {:packet, 7, %{hazards: h}} -> h
                 _ -> nil
               end)
    end

    test "at zero the bar and the nodes left go, and the player is sent out a little later" do
      {actions, %{left: 1}} = RelicLab.on_timer(:tick, 3, ctx(%{left: 2, run: 3}))
      assert {:timer, :tick, 1_000, 3} in actions

      {actions, %{left: 0} = state} = RelicLab.on_timer(:tick, 3, ctx(%{left: 1, run: 3}))
      refute Enum.any?(actions, &match?({:timer, :tick, _, _}, &1))
      assert {:despawn, {:creature_id, 68_954}} in actions
      assert {:despawn, {:creature_id, 68_975}} in actions
      assert {:despawn, {:creature_id, 6_153}} in actions
      assert {:timer, :out, 5_000, 3} in actions
      refute Enum.any?(actions, &match?({:leave_instance, _}, &1))

      assert {[{:leave_instance, :players}], _} = RelicLab.on_timer(:out, 3, ctx(state))
    end

    test "a player who leaves stops the countdown; its ticks and send-off are dropped" do
      player = %{type: :player, guid: 7, name: "Hunter"}

      {actions, state} = RelicLab.on_remove_from_map(player, ctx(%{left: 40, run: 1}))
      assert Enum.any?(actions, &match?({:packet, 7, %{hazards: []}}, &1))
      refute Enum.any?(actions, &match?({:packet, 7, %{hazard_id: 252}}, &1))
      assert %{left: nil, run: 2} = state

      assert :ok = RelicLab.on_timer(:tick, 1, ctx(state))
      assert :ok = RelicLab.on_timer(:out, 1, ctx(%{left: 0, run: 2}))
    end
  end
end
