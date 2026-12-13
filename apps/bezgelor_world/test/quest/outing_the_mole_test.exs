defmodule BezgelorWorld.Quest.OutingTheMoleTest do
  @moduledoc """
  "Outing the Mole" (7658, Dominion): "Scan personnel inside the Gold Legion Listening Post" (QuestObjective
  13944, ActivateEntity of Fort Communications Specialist 37723) and the hidden, required 13958 (KillCreature
  37723). The specialist has no activate spell and the player was given no scan ability (player report 1979).
  The quest's own spell, Spell4 40662 "Q7658 - Reading Vitals - Quest Spell" (10 m; its rows apply to creature
  37723 only), is granted by no table. The specialists are friendly to the player (Faction2 170); the quest
  foes rule (`Quest.Foes`) turns them hostile while 13958 is open, so the whole quest can be done: both steps
  are asserted here, on the same specialist.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, Foes, MemoryStore, QuestLog, ZoneAbilities}

  @quest 7658
  @scan 13_944
  @reading 40_662
  @specialist 37_723
  @specialist_at {-945.091, -919.3406, -1311.067}
  @dominion 166

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  test "Reading Vitals is the ability of the scan step, reaching 10 m, and does not use the unit up" do
    assert ZoneAbilities.spell_for(@scan) == @reading
    assert ZoneAbilities.radius(@reading) == 10.0
    refute ZoneAbilities.spends_unit?(@reading)
    assert {@reading, @scan} in Abilities.wanted(log([0, 0]))
    refute {@reading, @scan} in Abilities.wanted(log([1, 0]))
    # The hidden kill asks for the specialists from accept, whatever the scan has done.
    assert Foes.wanted(log([0, 0])) == MapSet.new([@specialist])
    assert Foes.wanted(log([1, 0])) == MapSet.new([@specialist])
  end

  test "the link ships off: with no setting it is not there" do
    Application.delete_env(:bezgelor_world, :mole_reading)
    on_exit(fn -> Application.put_env(:bezgelor_world, :mole_reading, true) end)
    off = ZoneAbilities.with_designed(ZoneAbilities.parse(nil))
    refute Map.has_key?(off.links, @scan)
  end

  test "the switch takes the link out" do
    Application.put_env(:bezgelor_world, :mole_reading, false)
    on_exit(fn -> Application.put_env(:bezgelor_world, :mole_reading, true) end)
    off = ZoneAbilities.with_designed(ZoneAbilities.parse(nil))
    refute Map.has_key?(off.links, @scan)
  end

  test "a reading and then a kill of the turned specialist complete the quest" do
    id = 74_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    # A zone of its own with one specialist standing where one stands in Auroria.
    {world_id, instance} = zone = start_zone()
    assert instance == 1
    specialist = spawn_creature(world_id, @specialist_at, creature_id: @specialist, faction: 170)

    {x, y, z} = @specialist_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 3.0, y, z},
        health: 100_000,
        character: [level: 20, faction_id: @dominion]
      )

    assert eventually(
             fn -> Instance.get_creature(zone, specialist).entity.faction == Foes.turned_faction() end,
             5_000
           )

    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{spell4_id: @reading, target_id: 0, client_cast_id: 7})
    assert eventually(fn -> match?([1, 0], objectives(id)) end, 8_000), inspect(objectives(id))
    # The scanned specialist is still there for the player to kill.
    refute_receive {:connection_message, {:hide_creature, ^specialist}}, 500

    Instance.damage_creature(zone, specialist, guid, 1_000_000)

    assert eventually(fn -> quest(id)[:state] == QuestLog.state(:achieved) end, 5_000),
           inspect(quest(id))
  end

  defp quest(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest])) || %{}
  defp objectives(id), do: quest(id)[:objectives]
end
