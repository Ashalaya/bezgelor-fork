defmodule BezgelorWorld.Zone.HazmatSuitTest do
  @moduledoc """
  Hazmat Training Course (5343, Whitevale): reports 406, 731, 1842 ("putting on the hazmat suit does not put on the
  hazmat suit, and you can't progress past 'recharge your hazmat suit'"). 1 completion, 4 holders at [1, 0].

  "Put on a Hazmat Suit" (7888) is done on a suit stand (TargetGroup 2340: Creature2 34645, 34646; activate spell
  1817, an Activate effect only). The Hazmat Suit Recharging Station (22731, objective 7890) is offered only by
  Prerequisite 18148: 7572 (QuestState(5343) AND UnderSpell(29564 "q5343 - Dominion Hazmat Suit", a DisguiseOutfit,
  until removed)) or 18146. Nothing gave the player 29564.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @quest 5343
  @suit 29_564
  @stand 34_645
  @at {2684.0, -976.1, -229.5}

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, quest) do
    if quest, do: MemoryStore.save_quest(id, quest)
    zone = start_zone(world_id: 964_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 23, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp spawn_stand(zone) do
    position = {2684.705, -976.093, -228.4541}
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{
          c.entity
          | creature_id: @stand,
            health: 100,
            position: position,
            level: 1
        })
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp wait_for(fun, ms \\ 4_000) do
    cond do
      fun.() -> true
      ms <= 0 -> false
      true -> Process.sleep(100) && wait_for(fun, ms - 100)
    end
  end

  test "using a suit stand puts the hazmat suit (29564) on, which the recharging station's prerequisite asks for",
       %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    Instance.activate_unit(zone, guid, spawn_stand(zone), :cast, 1)
    Process.sleep(2_600)

    assert wait_for(fn -> objectives(id) == [1, 0] end), "7888 done"
    assert wait_for(fn -> @suit in auras(zone, guid) end), "the suit on"
  end

  test "control: without the quest the stand gives nothing", %{id: id} do
    {zone, guid} = start(id, nil)
    Instance.activate_unit(zone, guid, spawn_stand(zone), :cast, 1)
    Process.sleep(3_000)
    refute @suit in auras(zone, guid)
  end
end
