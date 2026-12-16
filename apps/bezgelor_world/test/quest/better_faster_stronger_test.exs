defmodule BezgelorWorld.Quest.BetterFasterStrongerTest do
  @moduledoc """
  Better, Faster, Stronger (6889, Ellevar, Mistymurk Camp): reports 1216, 1461, 2374 ("the spiderbot control
  cannot be activated", "the only way to find her is to follow the arrow").

  The quest has two steps: 12686 "Activate the Spiderbot Controller" (SucceedCSI 12, `data` 32564) and 12591 "Find
  the Webwood Queen" (ActivateEntity 5, `data` 0, TargetGroup 6699 = the Webwood Queen 32491, markers 25100 at the
  queen and 25101 at the controller).

  In retail the controller turned the player into a Webwood Spiderbot: Spell4 36101 "Webwood Spiderbot - Q6889
  Disguise" (a Disguise as Creature2 32563 with Faction2 536 Spider, a Proxy of the action bar spell 36266, a
  ChangePhase and two property modifiers). Nothing in the client tables links the controller's activate spell 36063
  (an Activate and a Fluff effect, nothing else; its Spell4Base 21661 opens ClientSideInteraction 420, a YesNo window
  "Take control of a Webwood Spiderbot?") to 36101: retail's server script cast it after the yes. The server does not
  model that yet, so these tests pin what does work: the controller's use counts, and the queen's step can be done
  on foot by defeating her, so the quest and the ones after it are not blocked.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @quest 6889
  @controller 32_564
  @queen 32_491
  @activate_spell 36_063
  @disguise 36_101
  @spiderbot 32_563
  @controller_at {-2490.014, -764.2108, -2931.525}
  @queen_at {-2521.812, -695.2807, -2490.502}

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, quest, {x, y, z}) do
    if quest, do: MemoryStore.save_quest(id, quest)
    world_id = 963_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z},
        character: [level: 9, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp spawn_unit(zone, creature_id, position, faction, level, health) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{
          c.entity
          | creature_id: creature_id,
            health: health,
            max_health: health,
            position: position,
            level: level
        })
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 10})
      end)

    guid
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp wait_for(fun, ms \\ 4_000) do
    cond do
      fun.() -> true
      ms <= 0 -> false
      true -> Process.sleep(100) && wait_for(fun, ms - 100)
    end
  end

  test "answering yes to the Spiderbot Controller's window counts for 12686", %{id: id} do
    {zone, guid} =
      start(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil}, @controller_at)

    controller = spawn_unit(zone, @controller, @controller_at, 219, 1, 100)

    # ClientActivateUnitCast. 36063's Spell4Base (21661) is a ClientSideInteraction, 420: a YesNo
    # window "Take control of a Webwood Spiderbot?". The client answers 3 as it opens, then 1 for yes.
    collect_packets(100)
    Instance.activate_unit(zone, guid, controller, :cast, 1)
    start = await_spell_start(@activate_spell, 3_000)

    {:ok, cast_id, _} =
      BezgelorProtocol.PacketReader.read_uint32(BezgelorProtocol.PacketReader.new(start))

    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    assert wait_for(fn -> objectives(id) == [1, 0] end), "12686 done: #{inspect(objectives(id))}"
  end

  test "defeating the Webwood Queen counts for 12591 (the quest can be done on foot)", %{
    id: id
  } do
    {zone, guid} =
      start(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil}, @queen_at)

    queen = spawn_unit(zone, @queen, @queen_at, 1041, 10, 10_085)
    damage(zone, queen, guid, 20_000)

    assert wait_for(fn -> objectives(id) == [1, 1] end), "12591 done: #{inspect(objectives(id))}"
  end

  describe "reaching the queen (designed_quest_areas.json, objective 12591)" do
    alias BezgelorWorld.Quest.QuestLog
    alias BezgelorWorld.Zone.PlayerQuests

    defp walker(objectives) do
      %{
        character: %{id: nil, level: 9},
        quests: QuestLog.new([%{id: @quest, state: 1, objectives: objectives}]),
        guid: 1
      }
    end

    defp walk(objectives, position) do
      {player, _out} = PlayerQuests.moved(walker(objectives), 22, position)
      Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))
    end

    test "a player who has used the controller finds the queen by reaching her, with no spiderbot" do
      assert %{state: 2, objectives: [1, 1]} = walk([1, 0], @queen_at)
      # Within the marker's 15 m, not far from it.
      assert %{state: 2, objectives: [1, 1]} = walk([1, 0], {-2521.8 + 10.0, -695.3, -2490.5})
    end

    test "being far from her, or at the controller, does not find her" do
      assert %{state: 1, objectives: [1, 0]} = walk([1, 0], {-2521.8 + 60.0, -695.3, -2490.5})
      assert %{state: 1, objectives: [1, 0]} = walk([1, 0], @controller_at)
    end

    test "the controller is used first: the queen's marker does nothing before it" do
      assert %{state: 1, objectives: [0, 0]} = walk([0, 0], @queen_at)
    end
  end

  test "the client data: the controller's spell names no disguise; 36101 is the spiderbot disguise" do
    effects = fn spell ->
      for e <- Store.get_spell4_effects(spell), do: Map.get(e, :effectType, 0)
    end

    # Activate (7) and Fluff (17) only.
    assert Enum.sort(effects.(@activate_spell)) == [7, 17]

    assert Enum.any?(
             Store.get_spell4_effects(@disguise),
             &(Map.get(&1, :effectType) == 31 and Map.get(&1, :dataBits02) == @spiderbot)
           )
  end
end
