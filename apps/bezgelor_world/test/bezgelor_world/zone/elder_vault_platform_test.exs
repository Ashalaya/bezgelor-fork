defmodule BezgelorWorld.Zone.ElderVaultPlatformTest do
  @moduledoc """
  "SURVEILLANCE: Hacking the Grid" (Explorer Vista 1340, Levian Bay, The Elder Vault, world 1387), player report
  2515: using the Platform Control Panel (Creature2 48259) brought no platform, so the vista on the upper floor
  (WorldLocation2 20055, about 21 m above the panel) could not be reached.

  The panel's activate spell (Spell4 46659) is an Activate, two SetBusy rows and a RavelSignal: nothing in it
  brings a platform; retail's server did. The platform is Creature2 48235 ("Eldan Platform - ... m1340 - Explorer
  Vista"), a Platform unit no capture has, and its path is the client's Spline2 14767 (world 1387), which starts on
  the floor beside the panel and ends on the upper floor. It is a lift of `Zone.Lifts` that the panel sends.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Instance, Lifts}

  @world 1387
  @panel 48_259
  @platform 48_235
  @spline 14_767
  @activate_spell 46_659
  # The capture of the panel, and the vista mission's place (WorldLocation2 20055).
  @panel_at {-2746.737, -1330.5, -6122.9}
  @vista 20_055

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp node_position(n), do: {n.position0, n.position1, n.position2}

  describe "what the client data says" do
    test "the panel's activate spell brings no platform: Activate, SetBusy, SetBusy, RavelSignal" do
      {:ok, panel} = BezgelorData.get_creature(@panel)
      assert panel.description =~ "Platform Control Panel"
      assert panel.description =~ "m1340"

      types = for e <- Store.get_spell4_effects(@activate_spell), do: Map.get(e, :effectType)
      assert types == [0x07, 0x6B, 0x6B, 0x51]
    end

    test "the platform is a Platform unit of the same mission, and no capture has it" do
      {:ok, platform} = BezgelorData.get_creature(@platform)
      assert platform.description =~ "Eldan Platform"
      assert platform.description =~ "m1340"
      assert Map.get(platform, :creation_type) == 11

      {:ok, zone} = Store.get_creature_spawns(@world)

      captured =
        for k <- [:creature_spawns, :object_spawns],
            s <- Map.get(zone, k, []),
            s.creature_id == @platform,
            do: s

      assert captured == []
    end

    test "spline 14767 runs from the floor beside the panel to the upper floor by the vista" do
      assert {:ok, spline} = Store.get_spline(@spline)
      assert spline.world_id == @world

      first = spline.nodes |> hd() |> node_position()
      last = spline.nodes |> List.last() |> node_position()

      assert dist(first, @panel_at) < 12.0
      assert elem(last, 1) - elem(first, 1) > 19.0

      {:ok, vista} = Store.get_world_location(@vista)
      vista_at = {vista.position0, vista.position1, vista.position2}
      assert abs(elem(last, 1) - elem(vista_at, 1)) < 2.0
    end
  end

  describe "the zone" do
    test "the world's spawn definitions carry the platform as a lift on spline 14767 that the panel sends" do
      {:ok, defs, designed} = Creatures.world_spawn_defs(@world)
      assert [lift_def] = for(d <- defs, d.creature_id == @platform, do: d)
      assert lift_def in designed
      assert lift_def.entity_type == 11
      assert lift_def.lift["spline"] == @spline
      assert @panel in lift_def.lift["controls"]
    end

    test "using the panel sends the platform up" do
      zone =
        start_zone(world_id: @world, instance_id: 860_000 + System.unique_integer([:positive]))

      # At the panel, out of the platform's reach: only the panel can send it.
      guid =
        enter(zone, connection(),
          position: {-2744.0, -1330.5, -6121.5},
          character: [level: 5, faction_id: 166],
          health: 100_000
        )

      collect_packets(200)

      assert [%{entity: %{guid: panel}}] = creatures_of(zone, @panel, @panel_at, 3.0)

      lift = fn ->
        zone
        |> state()
        |> Lifts.lifts()
        |> Map.values()
        |> Enum.find(&(&1.creature_id == @platform))
      end

      assert %{at: :bottom, moving: nil} = lift.()

      Instance.activate_unit(zone, guid, panel)

      assert eventually(fn -> match?(%{moving: %{to: :top}}, lift.()) end, 8_000)
    end
  end

  defp state({world_id, instance_id}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
end
