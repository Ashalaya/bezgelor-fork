defmodule BezgelorWorld.Quest.OutingTheMoleTest do
  @moduledoc """
  "Outing the Mole" (7658, Dominion): "Scan personnel inside the Gold Legion Listening Post" (QuestObjective
  13944, ActivateEntity of Fort Communications Specialist 37723) and the hidden, required 13958 (KillCreature
  37723). The specialist has no activate spell and the player was given no scan ability (player report 1979).
  The quest's own spell, Spell4 40662 "Q7658 - Reading Vitals - Quest Spell" (10 m; its rows apply to creature
  37723 only), is granted by no table. The specialists are friendly to the player (Faction2 170).

  The quest is a scan-then-kill: its text says "Scan his team to discover the mole's identity and then
  eliminate that spy", and 13944 (index 0) comes before 13958 (index 1). The kill is hidden and not
  sequential, so the quest foes rule (`Quest.Foes`) would turn the specialists from the accept; the
  scan-first rule holds them at their own faction until 13944 is done, then turns them (player report 2677).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, Foes, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Spell.Unit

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
    # The hidden kill waits for the scan (13944, index 0) before it wants the specialists turned.
    assert Foes.wanted(log([0, 0])) == MapSet.new()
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

  test "a scanned specialist then turns, and the kill of it completes the quest" do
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

    # Accepted, not scanned: the specialist is the player's own side's, and does not attack.
    refute eventually(
             fn ->
               Instance.get_creature(zone, specialist).entity.faction == Foes.turned_faction()
             end,
             1_000
           )

    assert Unit.from_creature(Instance.get_creature(zone, specialist)).faction == 170
    refute Instance.get_creature(zone, specialist).ai.state == :combat

    collect_packets(200)

    # The scan credits 13944, and that is what turns the specialist.
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @reading,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(fn -> match?([1, 0], objectives(id)) end, 8_000), inspect(objectives(id))

    assert eventually(
             fn ->
               Instance.get_creature(zone, specialist).entity.faction == Foes.turned_faction()
             end,
             5_000
           )

    # The scanned specialist is still there for the player to kill.
    refute_receive {:connection_message, {:hide_creature, ^specialist}}, 500

    Instance.damage_creature(zone, specialist, guid, 1_000_000)

    assert eventually(fn -> quest(id)[:state] == QuestLog.state(:achieved) end, 5_000),
           inspect(quest(id))
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}
  defp objectives(id), do: quest(id)[:objectives]
end
