defmodule BezgelorWorld.Zone.SimCoreHologramsTest do
  @moduledoc """
  Report 2725 (GitHub #2261), "Sim Core: Marvelous Mimicry" (8833, Illium): inside Sim Core A-01, with the simulation
  booted, at 0 of 3 of "Destroy the Astrovoid Prisoners inside Sim Core A-01" (15863), and nothing there to fight.

  The objective has no map marker. Its QuestDirection (900) leads into the room (WorldLocation2 38342, zone 2530), but
  the prisoners' designed spawns stood round the quest giver on the surface, 90 m above. "Sim Core: A Remarkable
  Discovery" (8834, Thayd) had the same fault: its Dominion Trackers (objective 16453, QuestDirection 816) stood on the
  surface above Sim Core H-01. These are the two Sim Core quests with a kill step after the boot sequence; the later
  Sim Core quests have map markers for every step.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{DesignedSpawns, Faction}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, VisibilityGates}

  @rioters [47_368, 47_371, 47_374]
  @trackers [53_464, 53_465]

  @cores [
    # The player of report 2725 stood at `at`.
    %{
      name: "A-01 (8833)",
      quest: 8833,
      world: 22,
      faction: 166,
      at: {-2744.9, -954.9, -1175.9},
      marker: 38_342,
      targets: @rioters,
      floor: -954.9
    },
    %{
      name: "H-01 (8834)",
      quest: 8834,
      world: 51,
      faction: 167,
      at: {4397.6, -954.2, -2110.0},
      marker: 41_091,
      targets: @trackers,
      floor: -954.3
    }
  ]

  for core <- @cores do
    @core core

    describe "Sim Core #{core.name}" do
      test "with the simulation booted three holograms stand in the room, and destroying them achieves the quest" do
        core = @core
        {zone, guid, id} = enter_core(core, [1, 1, 3, 1, 0])

        found = in_room(zone, core)
        hidden = Instance.hidden_units(zone, guid)

        assert length(found) == 3,
               "#{length(found)} holograms in the room: #{inspect(Enum.map(found, & &1.entity.creature_id))}"

        for c <- found do
          refute MapSet.member?(hidden, c.entity.guid)

          assert Faction.units_hostile?(
                   %{type: :player, faction: core.faction},
                   %{
                     type: :creature,
                     faction: c.entity.faction,
                     creature_id: c.entity.creature_id
                   }
                 )

          Instance.damage_creature(zone, c.entity.guid, guid, 100_000)
        end

        assert eventually(
                 fn -> match?(%{objectives: [1, 1, 3, 1, 3], state: 2}, quest(id, core)) end,
                 3_000
               ),
               "quest after the three kills: #{inspect(quest(id, core))}"
      end

      test "before the boot sequence the holograms are not shown" do
        core = @core
        {zone, guid, _id} = enter_core(core, [1, 1, 3, 0, 0])
        hidden = Instance.hidden_units(zone, guid)

        found = in_room(zone, core)

        assert length(found) == 3
        for c <- found, do: assert(MapSet.member?(hidden, c.entity.guid))
      end

      test "every designed unit of the step stands on the room's floor, inside the objective's area" do
        core = @core
        {:ok, marker} = BezgelorProtocol.Teleport.world_location(core.marker)
        units = Enum.filter(DesignedSpawns.for_world(core.world), &(&1.quest_id == core.quest))

        assert length(units) == 3

        for u <- units do
          assert u.creature_id in core.targets
          [x, y, z] = u.position
          assert distance({x, y, z}, marker.position) <= 27.0
          assert abs(y - core.floor) <= 0.25, "#{u.creature_id} at height #{y}"
        end
      end
    end
  end

  describe "the step gates" do
    test "the holograms show only while their kill is the player's step" do
      for {ids, quest} <- [{@rioters, 8833}, {@trackers, 8834}], id <- ids do
        gate = VisibilityGates.gate(id)
        refute gate == nil, "#{id} has no gate"
        assert VisibilityGates.shown?(gate, log(quest, [1, 1, 3, 1, 0], 1))
        refute VisibilityGates.shown?(gate, log(quest, [1, 1, 3, 0, 0], 1))
        refute VisibilityGates.shown?(gate, log(quest, [1, 1, 3, 1, 3], 3))
        refute VisibilityGates.shown?(gate, QuestLog.new())
      end
    end
  end

  defp log(quest, objectives, state),
    do: QuestLog.new([%{id: quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  defp enter_core(core, objectives) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: core.quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    zone =
      start_zone(
        world_id: core.world,
        instance_id: 800_000 + System.unique_integer([:positive])
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: core.at,
        character: [level: 22, faction_id: core.faction],
        health: 100_000
      )

    collect_packets(200)
    {zone, guid, id}
  end

  defp in_room(zone, core) do
    for c <- Instance.creatures_in_range(zone, core.at, 45.0),
        c.entity.creature_id in core.targets,
        do: c
  end

  defp quest(id, core), do: get_in(MemoryStore.dump(id), [:quests, core.quest])

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
