defmodule BezgelorWorld.Quest.FlushTheAmbushTest do
  @moduledoc """
  "Flush the Ambush" (6625, Celestion; GitHub #1010, reports 281, 950, 1337): the Decloaking Grenade
  (Spell4 34684) on a Suspicious Bush (31054) counted for "Use the Decloaking Grenade to flush out
  $m(creature=30600) hiding in $m(creature=31054)" (objective 12521), but no Bonerazer Ambusher came
  out, so "Kill $m(creature=30600) hiding in $m(creature=31054)" (objective 10299) could only be done
  on the few ambushers already standing in the world.

  The client's own words: the quest's accepted text, "lob the decloaking grenade to reveal any
  ambushers in hiding. Should any emerge, execute them." (localizedTextIdReceiverTextAccepted 277872).
  Both objectives name the bushes as their units (targetGroupIdRewardPane 3570 = 31054, 31055); the
  kill objective's creature is not one of them, so it hides in them.

  Designed (docs/design/designed-values.md, Quests): a kill target that hides in the units of a
  SpellSuccess objective's TargetGroup comes out of the unit the player's spell searched, once per
  unit, and fights that player.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 6625
  @grenade 34_684
  @bush 31_054
  @ambusher 30_600
  @grenade_objective 12_521
  @kill_objective 10_299

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  describe "the rule" do
    test "the ambusher hides in the bushes the grenade searches" do
      info = %{quests: log([0, 0])}
      assert PlayerQuests.hidden_in(info, @grenade, @bush) == [@ambusher]
      assert PlayerQuests.hidden_in(info, @grenade, 31_055) == [@ambusher]
    end

    test "nothing hides in a unit outside the group, or from another spell" do
      info = %{quests: log([0, 0])}
      assert PlayerQuests.hidden_in(info, @grenade, @ambusher) == []
      assert PlayerQuests.hidden_in(info, 26_468, @bush) == []
    end

    test "nothing comes out once the kill objective is done, or without the quest" do
      {:ok, quest} = Info.get(@quest)
      kill = Enum.find_index(quest.objectives, &(&1.id == @kill_objective))
      done = List.replace_at([0, 0], kill, 5)
      assert PlayerQuests.hidden_in(%{quests: log(done)}, @grenade, @bush) == []
      assert PlayerQuests.hidden_in(%{quests: QuestLog.new([])}, @grenade, @bush) == []
    end
  end

  describe "in a zone" do
    test "a grenade on a bush counts, and an ambusher comes out of it to fight; its death counts" do
      id = 75_100 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

      {world_id, _} = zone = start_zone()
      {x, y, z} = at = {1204.193, -904.3789, -1971.643}
      bush = spawn_creature(world_id, at, creature_id: @bush, faction: 219, level: 8)

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 8.0, y, z},
          health: 100_000,
          character: [level: 8, faction_id: 167]
        )

      collect_packets(200)

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @grenade,
        target_id: bush,
        client_cast_id: 7
      })

      {:ok, quest} = Info.get(@quest)
      grenade = Enum.find_index(quest.objectives, &(&1.id == @grenade_objective))
      kill = Enum.find_index(quest.objectives, &(&1.id == @kill_objective))

      assert eventually(fn -> Enum.at(objectives(id), grenade) == 1 end, 5_000),
             inspect(objectives(id))

      ambusher = eventually(fn -> List.first(creatures_of(zone, @ambusher, at, 10.0)) end, 3_000)
      assert ambusher, "no Bonerazer Ambusher came out of the bush"
      assert length(creatures_of(zone, @ambusher, at, 50.0)) == 1

      Instance.damage_creature(zone, ambusher.entity.guid, guid, 1_000_000)

      assert eventually(fn -> Enum.at(objectives(id), kill) == 1 end, 5_000),
             inspect(objectives(id))
    end
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
