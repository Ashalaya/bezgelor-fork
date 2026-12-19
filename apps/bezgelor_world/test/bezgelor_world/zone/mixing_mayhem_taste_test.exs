defmodule BezgelorWorld.Zone.MixingMayhemTasteTest do
  @moduledoc """
  "Mixing Mayhem" (9586, Thayd, Shindig Hollow), issue #1058: after the three gather steps a player had no way to
  take the last step, "Taste test the Festive Mystery Drink" (objective 18316, a SucceedCSI on Creature2 63439).

  Played through the zone as the reporting players stood: the gather steps done, the player at the position of
  report 1307. The drink stands within reach, the player sees it, and using it achieves the quest.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}

  @quest 9586
  @drink 63_439
  # Where the player of report 1307 stood.
  @at {3702.9, -838.4, -1647.5}
  # The client's activation reach of the drink (Creature2 activateSpellMaxRange).
  @reach 5.0

  setup do
    id = 74_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 810_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "with the ingredients gathered, the player can drink the Festive Mystery Drink and the quest is achieved",
       %{id: id, zone: zone} do
    # The three gather steps (1, 6 and 6) are done; the taste test is at 0/1.
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [1, 6, 6, 0],
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 14, class: 7],
        health: 10_000
      )

    assert [drink] = creatures_of(zone, @drink, @at, @reach)
    refute MapSet.member?(Instance.hidden_units(zone, guid), drink.entity.guid)

    Instance.activate_unit(zone, guid, drink.entity.guid, :cast, 1)

    assert eventually(
             fn ->
               q = MemoryStore.dump(id).quests[@quest]
               q && q.objectives == [1, 6, 6, 1] && q.state == QuestLog.state(:achieved)
             end,
             15_000
           ),
           "quest after drinking: #{inspect(MemoryStore.dump(id).quests[@quest])}"
  end
end
