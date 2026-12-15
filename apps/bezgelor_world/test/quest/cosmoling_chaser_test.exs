defmodule BezgelorWorld.Quest.CosmolingChaserTest.Map do
  @moduledoc false
  use BezgelorWorld.Script

  # A Cosmoling 3 m from where the test player enters.
  @impl true
  def on_add_to_map(%{type: :player}, _ctx), do: [{:spawn, 28_530, {3.0, 0.0, 0.0}}]
  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.CosmolingChaserTest do
  @moduledoc """
  Cosmoling Chaser (Quest2 6410, Halon Ring) could not be done: "Use the Cosmoling Cryoflash to
  freeze Cosmolings running around" (QuestObjective 9848) is a SucceedCSI on Cosmoling 28530,
  which has no activate spell, and the Cryoflash (Spell4 33426 "Q6410 - Cosmoling Cryoflash - ...",
  a 1 s cast, 6 m: Activate, Fluff and DespawnUnit on its target) was given by no table.
  `tools/quest_zone_abilities.py`'s fifth rule makes it the objective's ability on the quest
  tracker, and the repeatable copies of the quest (6532, 9652, 9653) share it, as Cosmotail on the
  Rocks (6250 and copies) shares Spell4 32661.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 6410
  @objective 9848
  @cryoflash 33_426
  @cosmoling 28_530
  # The Cryoflash's caster prerequisite 36541 (type 26, InSubZone, NotEqual) refuses it in WorldZone 1482;
  # the player stands in the quest's own WorldZone, 1480.
  @halon_ring 1_480

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  test "the Cryoflash is the ability of every Cosmoling Chaser and Cosmotail on the Rocks objective" do
    for objective <- [9848, 10_131, 18_526, 18_527], do: assert(ZoneAbilities.spell_for(objective) == @cryoflash)
    for objective <- [9542, 10_132, 18_524, 18_525], do: assert(ZoneAbilities.spell_for(objective) == 32_661)
    assert ZoneAbilities.radius(@cryoflash) == 6.0

    log = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil}])
    assert {@cryoflash, @objective} in Abilities.wanted(log)
  end

  test "a Cryoflash at a Cosmoling freezes it: the objective counts" do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone = start_zone(scripts: [{:map, :all, BezgelorWorld.Quest.CosmolingChaserTest.Map, nil}])
    guid = enter(zone, connection(), id: id, position: {0.0, 0.0, 0.0}, character: [level: 10, world_zone_id: @halon_ring])
    [unit] = eventually(fn -> creatures_of(zone, @cosmoling, {3.0, 0.0, 0.0}, 5.0) end, 2_000)
    cosmoling = unit.entity.guid
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @cryoflash,
      target_id: cosmoling,
      client_cast_id: 7
    })

    assert eventually(fn -> objectives(id) == [1] end, 4_000)
  end
end
