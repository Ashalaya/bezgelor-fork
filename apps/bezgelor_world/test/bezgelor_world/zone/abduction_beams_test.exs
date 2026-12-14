defmodule BezgelorWorld.Zone.AbductionBeamsTest do
  @moduledoc """
  GitHub #1070 (player reports 1595, 1778, 2279, 2360): "Abduction Junction" (5833,
  Whitevale), QuestObjective 8842 (type 5 ActivateEntity, data 0, count 8, TargetGroup
  6309 = the Protostar Employee 26138): "Move through abduction beams to break their hold
  on Protostar Employees". Each employee floats in an Ikthian Abduction Beam (26137,
  captured 5 m below it or at its spot) under an Ikthian Abductor Ship (26136).

  Moving through a beam did nothing, and the employees could be fought and their kill
  counted: the employee has no activate spell and no prompt, but its model (Creature2ModelInfo
  375) has the humanoid auto attack (Spell4 5960), so it was not inert scenery and so no
  pass-through unit; and as an ActivateEntity target it was a kill target, which made a
  Protostar (Faction2 255) unit fightable. The Trapped Field Researcher 49405 ("Free the
  ... trapped in rift stasis ... by jump through the rift", 15973) is the same shape.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.Instance

  @employee 26_138
  @researcher 49_405

  # A Protostar Employee spawn in Whitevale (creature_spawns.json, world 51, spawn 5003) and
  # its beam, 5 m below it.
  @beam_foot {3037.136, -1051.955, 1207.952}
  @far {3087.0, -1051.955, 1207.952}

  setup_all do
    # Build the zone script registry once (about 6 s), not inside the first zone's load.
    _ = BezgelorWorld.Script.Registry.all()
    :ok
  end

  describe "which units are passed through" do
    test "the employees and the rift researcher are; the combatants of other move-through steps are not" do
      assert ObjectiveRules.pass_through_text?(8842)

      for creature_id <- [@employee, @researcher],
          do: assert(ObjectiveRules.pass_through_unit?(creature_id), "#{creature_id}")

      # Windyburrow critters (TargetGroup 2190 of 7140, "Gain a jump boost by moving through an
      # Eldan Power Converter"), the Roseguard of 17798, Halonzoa of 9757: hostile combatants.
      for creature_id <- [17_094, 17_097, 17_098, 17_099, 54_653, 29_592, 27_512],
          do: refute(ObjectiveRules.pass_through_unit?(creature_id), "#{creature_id}")
    end

    test "a player cannot fight an employee; its rescue is by moving through it" do
      refute Faction.kill_target?(@employee)

      employee = %{type: :creature, faction: 255, creature_id: @employee}

      for player_faction <- [166, 167] do
        player = %{type: :player, faction: player_faction, reputation: %{}}
        refute Faction.units_hostile?(player, employee), "player faction #{player_faction}"
      end
    end
  end

  describe "in Whitevale" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      # Quest 5833 accepted: objective 8842 at 0/8.
      MemoryStore.save_quest(id, %{id: 5833, state: 1, flags: 2, objectives: [0], reset: nil})

      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "moving through a beam saves its employee, once", %{id: id, zone: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @far,
          character: [level: 28, faction_id: 166],
          health: 1_000
        )

      collect_packets(200)

      Instance.player_moved(zone, guid, @far, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [0]

      Instance.player_moved(zone, guid, @beam_foot, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1], "moving through the beam did not save the employee"

      Instance.player_moved(zone, guid, @far, nil)
      Instance.player_moved(zone, guid, @beam_foot, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1]
    end
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, 5833]) || %{})[:objectives]
end
