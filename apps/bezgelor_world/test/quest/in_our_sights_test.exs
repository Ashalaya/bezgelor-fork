defmodule BezgelorWorld.Quest.InOurSightsTest do
  @moduledoc """
  "In Our Sights" (4675, Galeras, GitHub #1789): "Use the targeting flare to mark Stormwing Catapults for artillery
  strikes" (QuestObjective 7032, ActivateTargetGroupChecklist on TargetGroup 2347 = the catapults 17076, 17406-17408,
  18478, count 3). The catapults have no activate spell, and the quest's spell, Spell4 26606 "Q4675 - Marking for
  Artillery" (the virtual item 188 "Range Marker" the quest pushes), is granted by no table: the step could not be done.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 4675
  @mark 7032
  @flare 26_606
  @catapult 17_076
  @at {6571.449, -804.1283, -2862.649}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the flare is the ability of the step while it is open, and a marked catapult stays in view" do
    assert ZoneAbilities.spell_for(@mark) == @flare
    assert ZoneAbilities.radius(@flare) == 35.0
    refute ZoneAbilities.spends_unit?(@flare)
    assert {@flare, @mark} in Abilities.wanted(log([0]))
    refute {@flare, @mark} in Abilities.wanted(log([3]))
  end

  test "a flare cast near a catapult marks it, once" do
    id = 74_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()
    spawn_creature(world_id, @at, creature_id: @catapult, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 10.0, y, z}, character: [level: 21])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{spell4_id: @flare, target_id: 0, client_cast_id: 7})
    assert eventually(fn -> progress(id) == [1] end, 8_000)

    # The same catapult does not count twice.
    Process.sleep(2_500)
    Instance.cast_objective_ability(zone, guid, %{spell4_id: @flare, target_id: 0, client_cast_id: 8})
    Process.sleep(3_000)
    assert progress(id) == [1]
  end
end
