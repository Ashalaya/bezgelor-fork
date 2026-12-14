defmodule BezgelorWorld.Quest.EvacuateTempestRefugeTest do
  @moduledoc """
  "Evacuate Tempest Refuge" (5207): "Shout at Tempest Refuge Citizens to warn them" (QuestObjective 7562:
  ActivateEntity, count 5, TargetGroup 7619 = the citizens 21039, 21041 and 21053, none with an activate
  spell). The step's `data` is Spell4 28755 "Q5207 - Shout Evacuation Orders - Galeras - Tract 1", whose only
  effect is a RavelSignal and which no client table grants: nothing to shout with (reports 1256, 1432, 1611,
  1948). The same shape in "Burn the Brides" (7411): QuestObjective 13777, `data` Spell4 39937 "Q7411 -
  Incinerate Corpse", TargetGroup 5720.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 5207
  @warn 7562
  @shout 28_755
  @citizen 21_039
  @at {5137.7, -898.9, -2357.8}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the shout is the ability of the step while it is open" do
    assert ZoneAbilities.spell_for(@warn) == @shout
    assert {@shout, @warn} in Abilities.wanted(log([0]))
    refute {@shout, @warn} in Abilities.wanted(log([5]))
  end

  test "Burn the Brides: Incinerate Corpse is the ability of its step" do
    assert ZoneAbilities.spell_for(13_777) == 39_937
    assert ZoneAbilities.radius(39_937) == 10.0
  end

  test "a shout beside a citizen counts that one" do
    id = 74_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()
    spawn_creature(world_id, @at, creature_id: @citizen, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 15])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @shout,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(fn -> match?([n] when n > 0, progress(id)) end, 8_000)
  end
end
