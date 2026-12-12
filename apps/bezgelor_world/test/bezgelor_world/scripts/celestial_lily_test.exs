defmodule BezgelorWorld.Scripts.CelestialLilyTest do
  @moduledoc """
  The Celestial Lilies of Celestion (Creature2 34558, GitHub #1862) were drawn usable and nothing
  came of using them: they have no activate spell, and their achievement, 2366 "Celestial Tender"
  (type 12), was awarded by nothing. A use now awards 2366 and takes the lily out of that player's
  view (`BezgelorWorld.Scripts.CelestialLily`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.CelestialLily

  @lily 34_558
  @tender 2366
  @lily_at {2560.0, -964.8, -2265.0}

  describe "the client data" do
    test "the lily has no activate spell and is shown until 2366 is held" do
      assert {:ok, lily} = BezgelorData.Store.get_creature_full(@lily)
      assert lily.description =~ "A2366"
      assert lily.activateSpellCastTime == 2000

      for slot <- 0..3,
          do: assert(Map.get(lily, String.to_atom("spell4IdActivate0#{slot}")) in [nil, 0])

      assert {:ok, %{prerequisiteTypeId0: 7, objectId0: @tender}} =
               BezgelorData.Store.get_prerequisite(lily.prerequisiteIdVisibility)

      assert {:ok, %{achievementTypeId: 12}} = BezgelorData.Store.get_achievement(@tender)
      assert CelestialLily.achievement() == @tender
    end

    test "the script is bound to the lily" do
      assert {CelestialLily, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @lily)
    end
  end

  describe "a player at a lily in Celestion" do
    setup do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 906_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@lily], CelestialLily, nil}]
        )

      [lily | _] = creatures_of(zone, @lily, @lily_at, 10.0)
      {:ok, zone: zone, lily: lily.entity.guid}
    end

    defp player(zone) do
      id = 9_303_000 + System.unique_integer([:positive])
      {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)
      guid = enter(zone, connection(), id: id, position: @lily_at, character: [faction_id: 167])
      _ = collect_packets(300)
      guid
    end

    # One zone for both packets: world 51 is slow to start.
    test "using it, by either activation packet, awards Celestial Tender and the lily leaves the player's view",
         %{zone: zone, lily: lily} do
      guid = player(zone)
      Instance.activate_unit(zone, guid, lily)
      assert_receive {:progress, {:scripted_grant, @tender}}, 3_000
      assert eventually(fn -> hidden?(zone, guid, lily) end, 3_000)

      other = player(zone)
      refute hidden?(zone, other, lily)
      Instance.activate_unit(zone, other, lily, :plain)
      assert_receive {:progress, {:scripted_grant, @tender}}, 3_000
      assert eventually(fn -> hidden?(zone, other, lily) end, 3_000)
    end
  end

  defp hidden?(zone, player, unit) do
    {world_id, instance_id} = zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
    hidden = get_in(state, [Access.key(:player_info), player, :script_hidden]) || MapSet.new()
    unit in hidden
  end
end
