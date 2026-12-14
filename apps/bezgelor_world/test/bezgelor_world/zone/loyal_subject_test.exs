defmodule BezgelorWorld.Zone.LoyalSubjectTest do
  @moduledoc """
  A Loyal Subject (8109, Dominion, Augment Facility X426 in Whitevale): report 1767, "The quest step completes, but
  the forcefield does not disengage."

  Scientist Bizi (40432) waits in the Eldan Prison (Creature2 26934, captured spawn on map prop 1175533, 2 m from
  him). The client draws the prison open (ModelSequence 1122) under the first of its animation priorities that holds
  and shut (1118) otherwise: 9338 UnderSpell(32297 "Q5932 Vis Check"), 32874 QuestState(5932) Achieved or Completed,
  33705 InTriggerVolume (which the client always fails). The client evaluates them with the player as the primary
  unit (WildStar64.exe 1.7.8.16042 0x14046c700 passes the local player and the prison; case 0xf of 0x1404a2100 reads
  the primary unit's auras). So the Exile of 5932 sees it open by quest state, and a Dominion of 8109 only under
  32297. The last step of 8109 is "Deactivate the Prison Force Field Controls" (objective 14655, Creature2 27361),
  whose activate spell 42287 sends the Dominion's own RavelSignal (13654, under Prerequisite 18, base faction 166)
  to retail's server script; nothing in the client data puts the player under 32297.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Instance

  @quest 8109
  @controls 27_361
  @vis_check 32_297
  # The prison's open priorities (Creature2 26934 prerequisiteIdPriority00 and 01).
  @prison_open [9338, 32_874]
  @at {1951.1, -1030.7, 712.5}
  @controls_at {1952.304, -1030.616, 713.6205}

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, quest) do
    if quest, do: MemoryStore.save_quest(id, quest)
    zone = start_zone(scripts: nil)

    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 29, faction_id: 166, class: 1],
        health: 10_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp spawn_controls(zone) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @controls_at)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{
          c.entity
          | creature_id: @controls,
            health: 100,
            position: @controls_at,
            level: 30,
            faction: 219
        })
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  defp stored(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  defp prison_open?(zone, guid, id) do
    %{state: state, objectives: objectives} = stored(id)

    unit = %{
      auras: auras(zone, guid),
      quests:
        BezgelorWorld.Quest.QuestLog.new([
          %{id: @quest, state: state, flags: 0, objectives: objectives, reset: nil}
        ])
    }

    Enum.any?(@prison_open, &Prerequisite.met?(&1, unit))
  end

  test "deactivating the controls completes the step and opens the prison", %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 0, objectives: [1, 1, 0], reset: nil})
    refute prison_open?(zone, guid, id), "the prison is shut before the step"

    # ClientActivateUnitCast; the controls' activate spell (42287) has a 3 s cast.
    Instance.activate_unit(zone, guid, spawn_controls(zone), :cast, 1)

    assert eventually(fn -> match?(%{objectives: [1, 1, 1]}, stored(id)) end, 6_000),
           "objective 14655 done"

    assert eventually(fn -> @vis_check in auras(zone, guid) end, 3_000),
           "the player is under 32297, the prison's first open priority"

    assert prison_open?(zone, guid, id)
  end

  test "without 8109 in the log the controls give nothing", %{id: id} do
    {zone, guid} = start(id, nil)
    Instance.activate_unit(zone, guid, spawn_controls(zone), :cast, 1)
    Process.sleep(4_000)
    refute @vis_check in auras(zone, guid)
  end
end
