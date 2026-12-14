defmodule BezgelorWorld.Quest.GrimvaultConduitTest do
  @moduledoc """
  Quest 8582 "System Sweep" (Grimvault, the Conduit): "Use deletion grenades on $m(creature=50558),
  then kill the resulting $m(creature=50557) in the Conduit". The grenade is Spell4 43117 "Q8582 -
  Deletion Grenade" (Spell4Base 27296, a player tooltip). No client table grants it, so the player
  never has it on the tracker and the step cannot be done. Its effect is a DespawnUnit (97) on the
  Energy Worm 50558, which is a member of the objective's TargetGroup 7728 (50558, 50557); the
  objective is KillCreature 15351 on 50557 (count 15).

  The link is `quest_zone_abilities.json` (the seventh rule of tools/quest_zone_abilities.py): the
  grenade is the ability of objective 15351, aimed at the worm, reach its own max range (25 m), and
  it uses the worm up. The 50557 spawns stay as they are (designed_spawns.json).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, QuestLog, ZoneAbilities}

  @quest 8582
  @objective 15_351
  @grenade 43_117
  @worm 50_558

  test "the grenade is the ability of the kill objective, and the tracker offers it while the objective is open" do
    assert ZoneAbilities.spell_for(@objective) == @grenade
    assert ZoneAbilities.objectives_of(@grenade) == [@objective]
    assert ZoneAbilities.radius(@grenade) == 25.0
    assert ZoneAbilities.spends_unit?(@grenade)

    log = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil}])
    assert {@grenade, @objective} in Abilities.wanted(log)
    assert Abilities.allowed?(log, @grenade)

    done = QuestLog.new([%{id: @quest, state: 2, flags: 2, objectives: [15], reset: nil}])
    refute Abilities.allowed?(done, @grenade)
  end

  test "the grenade is aimed at the Energy Worm of the objective's group, and only that one" do
    assert ZoneAbilities.targets(@grenade) == [@worm]
  end
end
