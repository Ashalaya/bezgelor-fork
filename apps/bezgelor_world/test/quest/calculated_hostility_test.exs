defmodule BezgelorWorld.Quest.CalculatedHostilityTest do
  @moduledoc """
  GitHub #2241: "Calculated Hostility" (6025, Whitevale, the Protostar Housing Initiative) counts the
  Silverscale Ikthians (QuestObjective 9170, KillTargetGroup 2941 = Creature2 26778, 26340 and 54791,
  Faction2 340); the friendly Protostar Employees (Creature2 26138, Faction2 255 "Protostar", friendly
  to both player factions) must stay out of the fight. On 1.2.3 they did not: another quest's
  kill-or-use rule made the employees quest kill targets (`Faction.kill_target?/1`), so the player's
  side could hurt them (`Faction.at_peace?/3` is false for a kill target) and, once hit, the quest
  foe rule (`Quest.Foes`) turned them Hates Player and they joined the fight.

  The other quest is "Abduction Junction" (5833), whose objective 8842 (ActivateEntity, TargetGroup
  6309 = the employees) sends the player through the abduction beams: its kill-or-use reading put the
  employees in the quest kill targets. #2218 made a unit the player frees by moving through it no kill
  target (`Quest.ObjectiveRules.pass_through_unit?/1`, `Faction.freed_by_use?/1`). Its test
  (`Zone.AbductionBeamsTest`) covers 5833's own step; this one covers 6025's fight over the same
  employees, with both quests accepted.

  The employees in Whitevale (world 51) are the units at risk. The zone tests place an employee and an
  Ikthian a few metres apart in a test zone (not the Whitevale map): an area attack aimed at the Ikthian
  must not touch the employee, and a direct attack on the employee must do nothing, with 6025 and 5833
  accepted. The data test checks the nine Whitevale spawns of Creature2 26138.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Foes, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  @quest 6025
  @abduction 5833
  @objective 9170
  @employee 26_138
  @employees [26_138, 26_286, 26_972]
  # The Silverscale Ikthians of objective 9170 (Creature2 26778, 26340, 54791).
  @ikthians [26_778, 26_340, 54_791]
  # The Medic's Discharge (Spell4Base 38201): a channelled cone with three pulses.
  @discharge 38_201
  # The Warrior's Relentless Strikes (Spell4Base): one target, one hit.
  @relentless 18_309

  @pos {1000.0, 10.0, 1000.0}

  @moduletag timeout: 120_000

  setup_all do
    # The script registry is built once here, not inside the first zone load of a test.
    _ = BezgelorWorld.Script.Registry.all()
    :ok
  end

  describe "the quest's data" do
    test "6025 counts the Silverscale Ikthians, not the Protostar Employees" do
      {:ok, info} = Info.get(@quest)
      [objective] = info.objectives

      assert objective.id == @objective
      assert objective.type == 8
      assert Enum.sort(Foes.targets(objective)) == Enum.sort(@ikthians)

      for id <- @employees, do: refute(id in Foes.targets(objective), "#{id}")
    end

    test "the quest's units are placed in Whitevale, where the players fight them" do
      {:ok, zone} = BezgelorData.Store.get_creature_spawns(51)
      ids = MapSet.new(zone.creature_spawns, & &1.creature_id)

      for id <- @ikthians ++ [@employee],
          do: assert(MapSet.member?(ids, id), "#{id} is placed nowhere")
    end

    test "the Ikthians are hostile to both sides and the employees are at peace" do
      for id <- @ikthians do
        faction = faction_of(id)

        for side <- [166, 167] do
          player = %{type: :player, faction: side, reputation: %{}}

          assert Faction.units_hostile?(
                   player,
                   %{type: :creature, faction: faction, creature_id: id}
                 ),
                 "the Ikthian #{id} is no fight for side #{side}"
        end
      end

      for id <- @employees do
        faction = faction_of(id)

        for side <- [166, 167] do
          player = %{type: :player, faction: side, reputation: %{}}

          refute Faction.units_hostile?(
                   player,
                   %{type: :creature, faction: faction, creature_id: id}
                 ),
                 "the employee #{id} can be fought by side #{side}"
        end
      end
    end

    test "an employee is no kill target, and no accepted quest asks for one to be turned" do
      for id <- @employees do
        refute Faction.kill_target?(id), "creature #{id} is a kill target"
      end

      # Both quests are for both sides, so the quest-foe rule (`Quest.Foes`: a kill whose target
      # the player's own side cannot fight) leaves them alone; 6025's kill counts the Ikthians,
      # which the player fights anyway, and 5833's beam step only frees its employees.
      for quest <- [@quest, @abduction] do
        {:ok, info} = Info.get(quest)
        assert Info.field(info, :questPlayerFactionEnum) == 2

        log =
          QuestLog.new([
            %{
              id: quest,
              state: 1,
              flags: 2,
              objectives: List.duplicate(0, length(info.objectives)),
              reset: nil
            }
          ])

        assert Foes.wanted(log) == MapSet.new(), "quest #{quest} wants a unit turned"
      end
    end
  end

  describe "in a test zone, with 6025 and 5833 accepted" do
    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      # Both accepted with every objective open, as a player who took the two quests has them.
      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

      MemoryStore.save_quest(id, %{
        id: @abduction,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

      zone = start_zone(instance_id: 840_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "an area attack at an Ikthian leaves the employee beside it unharmed and at peace", %{
      id: id,
      zone: zone
    } do
      player =
        enter(zone, connection(),
          id: id,
          position: @pos,
          character: [class: 4, level: 30, faction_id: 166],
          health: 50_000
        )

      ikthian = spawn_unit(zone, 26_778, ahead(@pos, 0.0, 4.0), 5_000, 340)
      employee = spawn_unit(zone, @employee, ahead(@pos, 0.25, 4.5), 5_000, 255)

      cast_spell(zone, player, @discharge, ikthian)

      wait_until(
        fn -> creature_health(zone, ikthian) < 5_000 end,
        6_000,
        "Discharge did not hurt the Ikthian"
      )

      # The channel's last pulse is 1.25 s in; give it time to land everywhere.
      Process.sleep(2_000)

      c = Instance.get_creature(zone, employee)
      assert c.entity.health == 5_000, "the area attack hurt the Protostar Employee"
      assert c.ai.threat_table == %{}, "the employee took threat from the player"
      refute c.ai.state == :combat, "the employee joined the fight"

      assert script_errors(zone) == []
    end

    test "a direct attack on an employee does nothing and it does not turn", %{id: id, zone: zone} do
      player =
        enter(zone, connection(),
          id: id,
          position: @pos,
          character: [class: 1, level: 30, faction_id: 167],
          health: 50_000
        )

      employee = spawn_unit(zone, @employee, ahead(@pos, 0.0, 3.0), 5_000, 255)

      assert Instance.get_creature(zone, employee).entity.faction == 255

      cast_spell(zone, player, @relentless, employee)
      Process.sleep(40)
      cast_spell(zone, player, @relentless, employee, 2)
      Process.sleep(2_000)

      c = Instance.get_creature(zone, employee)
      assert c.entity.health == 5_000, "the player's direct attack hurt the Protostar Employee"
      assert c.entity.faction == 255, "the employee turned hostile"
      assert c.ai.threat_table == %{}
      refute c.ai.state == :combat, "the employee joined the fight"

      assert script_errors(zone) == []
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp faction_of(creature_id) do
    {:ok, c} = BezgelorData.Store.get_creature_full(creature_id)
    Map.get(c, :factionId) || 0
  end

  defp spawn_unit(zone, creature_id, position, health, faction) do
    # Creature template 1 spawns any unit; the creature id and faction are set as the spawn's own
    # (a static spawn's faction rows decide the fight, not the Creature2 row).
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: creature_id,
            level: 30,
            health: health,
            max_health: health,
            faction: faction
        }

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 0})
      end)

    guid
  end

  defp creature_health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  # `distance` m in front of a unit at `position` facing `yaw` (Spell.Telegraph's placement).
  defp ahead(position, yaw, distance),
    do: BezgelorCore.Telegraph.point_for_telegraph(position, yaw + :math.pi() / 2, distance)

  defp wait_until(fun, timeout, message) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline, message)
  end

  defp poll(fun, deadline, message) do
    case fun.() do
      result when result not in [nil, false] -> result
      _ -> retry(fun, deadline, message)
    end
  end

  defp retry(fun, deadline, message) do
    if System.monotonic_time(:millisecond) > deadline, do: flunk(message)

    Process.sleep(50)
    poll(fun, deadline, message)
  end

  defp cast_spell(zone, guid, base, target, n \\ 1),
    do:
      Instance.cast_spell(zone, guid, %{
        spell4_base_id: base,
        target_id: target,
        client_cast_id: n
      })
end
