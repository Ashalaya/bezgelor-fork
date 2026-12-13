defmodule BezgelorWorld.Scripts.NorthernWildsAvalancheTest do
  @moduledoc """
  The Northern Wilds avalanche never slid, so achievement 3504 "Snow Smash" (type 12) could not be
  had (`Scripts.NorthernWildsAvalanche`); the captured avalanches are still not spawned.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Script.TimedHazard
  alias BezgelorWorld.Scripts.NorthernWildsAvalanche, as: Avalanche
  alias BezgelorWorld.Zone.SceneProps

  @avalanche 15_615
  @snow_smash 3504
  @knockdown 26_298
  @no_reapply 26_327

  # The foot of the slope, on the path (the end of Spline2 3873).
  @foot {4025.0, -724.0, -5544.0}

  describe "the data" do
    test "the lanes are splines of the Northern Wilds that start high and end on the path" do
      assert [{:tower_path_slope, [3873, 3916, 3915] = lanes, 3}] = Avalanche.routes()

      for id <- lanes do
        assert {:ok, %{world_id: 426}} = Store.get_spline(id)
        points = TimedHazard.lane(id)
        {_, top, _} = hd(points)
        {_, bottom, _} = List.last(points)
        assert top - bottom > 70.0
        assert BezgelorWorld.Script.Context.distance(List.last(points), @foot) < 60.0
      end

      assert Enum.map(lanes, &round(TimedHazard.length_of(TimedHazard.lane(&1)))) == [
               277,
               199,
               321
             ]
    end

    test "the creature, the spells and the achievement are those of the client data" do
      assert {:ok, %{description: "Avalanche - Northern Wilds - Explorer Event"}} =
               Store.get_creature_full(@avalanche)

      assert {:ok, %{achievementTypeId: 12, worldZoneId: 35}} = Store.get_achievement(@snow_smash)

      assert {:ok, %{description: "Knockdown - Avalanche Proxy - Tier 1"}} =
               BezgelorData.get_spell(@knockdown)

      # The knockdown: CC state 8 for 2.5 s, refused while the target has 26327.
      effects = Store.get_spell4_effects(@knockdown)
      assert Enum.any?(effects, &match?(%{effectType: 4, dataBits00: 8, durationTime: 2_500}, &1))
      assert Enum.any?(effects, &match?(%{effectType: 26, dataBits00: @no_reapply}, &1))

      # The script's per-player cooldown is 26327's own duration.
      assert [%{durationTime: no_reapply_ms}] = Store.get_spell4_effects(@no_reapply)
      assert Avalanche.hazard().hit_cooldown_ms == no_reapply_ms
    end

    test "the captured avalanches stay unspawned" do
      assert SceneProps.unrun_event?(@avalanche)
    end
  end

  describe "in the Northern Wilds" do
    setup do
      zone =
        start_zone(
          world_id: 426,
          instance_id: 908_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, Avalanche, nil}]
        )

      {:ok, zone: zone}
    end

    defp player(zone, at) do
      id = 9_305_000 + System.unique_integer([:positive])
      {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          luck: false,
          character: [level: 3, world_zone_id: 35]
        )

      _ = collect_packets(300)
      guid
    end

    defp hurt?(zone, guid) do
      {:ok, %{health: health, max_health: max}} = Instance.get_entity(zone, guid)
      health < max
    end

    defp avalanches(zone), do: creatures_of(zone, @avalanche, @foot, 400.0)

    test "a player at the foot of the slope is caught, knocked down and gets Snow Smash", %{
      zone: zone
    } do
      at = List.last(TimedHazard.lane(3873))
      guid = player(zone, at)
      assert avalanches(zone) == []

      trigger(zone, "NorthernWildsAvalanche", :on_timer, [{:check, :tower_path_slope}, nil])
      assert eventually(fn -> avalanches(zone) != [] end, 3_000)

      assert_receive {:progress, {:scripted_grant, @snow_smash}}, 20_000

      assert Enum.any?(
               actions(zone),
               &match?({"NorthernWildsAvalanche", {:award, ^guid, @snow_smash}}, &1)
             )

      assert Enum.any?(
               actions(zone),
               &match?(
                 {"NorthernWildsAvalanche", {:apply_aura, ^guid, @knockdown, runner}}
                 when is_integer(runner),
                 &1
               )
             )

      # The knockdown lands: the player is hurt (look at once: out of combat, health comes back
      # within seconds) and knocked down (CC state set).
      assert eventually(fn -> hurt?(zone, guid) end, 1_500)
      assert Enum.any?(collect_packets(1_000), &match?({:server_entity_cc_state_set, _}, &1))
    end

    test "nobody near the slope: no avalanche", %{zone: zone} do
      _guid = player(zone, {3847.0, -675.0, -5282.0})

      trigger(zone, "NorthernWildsAvalanche", :on_timer, [{:check, :tower_path_slope}, nil])
      Process.sleep(1_500)
      assert avalanches(zone) == []
    end

    test "an avalanche leaves at the foot of its slope", %{zone: zone} do
      _guid = player(zone, @foot)

      trigger(zone, "NorthernWildsAvalanche", :on_timer, [{:set_off, :tower_path_slope, 0}, nil])
      assert eventually(fn -> length(avalanches(zone)) == 1 end, 3_000)

      trigger(zone, "NorthernWildsAvalanche", :on_timer, [
        {:gone, {:avalanche, :tower_path_slope, 0}},
        nil
      ])

      assert eventually(fn -> avalanches(zone) == [] end, 3_000)
    end
  end
end
