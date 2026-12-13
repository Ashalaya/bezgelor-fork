defmodule BezgelorWorld.Quest.SplorgSnifflesTest do
  @moduledoc """
  GitHub #1960 (report 2549): "Splorg Sniffles" (5063, Whitevale) stops at "Watch Mitsy feed Wiggles the medicine"
  (QuestObjective 7315, sequential after "Return to Mitsy", 7314). Its only unit, the personal-phase Mr. Wiggles
  "Happy Vignette" 20499, gives the player nothing to press; retail played the scene by server script. The step is
  done by being within 10 m of Wiggles once Mitsy has been talked to (designed, docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}

  @quest 5063
  @wiggles 20_499
  # Beside Mitsy Grassdancer (19930), where the hand-back is talked.
  @at_mitsy {5234.0, -971.0, -74.0}
  # Report 2549's filed position, far from Snowfade Grounds.
  @away {4848.9, -937.3, -208.2}

  setup do
    id = 75_060 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 846_060 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "Wiggles is an approach unit with a 10 m reach" do
    assert ObjectiveRules.approach_unit?(@wiggles)

    assert_in_delta ObjectiveRules.approach_radius(@wiggles),
                    BezgelorWorld.Spell.Unit.hit_radius(@wiggles) + 10.0,
                    0.01
  end

  test "once Mitsy is talked to, being by Wiggles finishes the watch", %{id: id, zone: zone} do
    seed(id, [1, 12, 1, 0])
    guid = enter(zone, connection(), id: id, position: @away, character: [level: 23])
    Instance.player_moved(zone, guid, @away, nil)
    Process.sleep(500)
    assert objectives(id) == [1, 12, 1, 0]

    Instance.player_moved(zone, guid, @at_mitsy, nil)
    assert eventually(fn -> objectives(id) == [1, 12, 1, 1] end, 3_000), inspect(objectives(id))
  end

  test "not before Mitsy is talked to", %{id: id, zone: zone} do
    seed(id, [1, 12, 0, 0])
    guid = enter(zone, connection(), id: id, position: @away, character: [level: 23])
    Instance.player_moved(zone, guid, @at_mitsy, nil)
    Process.sleep(1_000)
    assert objectives(id) == [1, 12, 0, 0]
  end

  defp seed(id, progress),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: progress,
        reset: nil
      })

  defp objectives(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]
end
