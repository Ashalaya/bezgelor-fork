defmodule BezgelorWorld.Quest.ShowAndTellTest do
  @moduledoc """
  GitHub #1585: "Show and Tell" (4766, Galeras). Its fourth step, "Return the Captive Honeysting Buzzbing to Mesmer
  Radu at his camp" (QuestObjective 7525, an ActivateEntity whose TargetGroup 6360 is Radu's personal unit 22274),
  had no completion on the live server: the captive (Creature2 18400) has no spawn or summon in our data, and no
  player's client sent an activation of Radu at that step (production, read only: 13 characters at that step, none
  past it, 0 completions). Coming to Radu while that step is the open one now counts (designed,
  docs/design/designed-values.md, Quests; switch `show_and_tell_stand_in`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 4766
  # Mesmer Radu's personal unit 22274 (designed spawn, world 51) and a spot 15 m away, out of his reach.
  @radu {4555.92, -856.825, -2265.439}
  @outside {4555.92, -856.825, -2250.439}
  # The marker of the last step (WorldLocation2 12971).
  @marker {4552.92, -856.92, -2265.44}

  setup do
    id = 76_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 861_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "coming to Radu with the buzzbing caught returns it", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)

    assert eventually(fn -> Enum.take(objectives(id) || [], 4) == [1, 1, 1, 1] end, 3_000),
           inspect(objectives(id))
  end

  # Talk range: the reported stops at Radu were 3.9 to 4.2 m away (bug reports), outside the 3.2 m column
  # of his model. A stop at 4 m, reached from outside, counts while the switch is on (the default).
  @talk_stop {4555.92, -856.825, -2261.439}

  test "a stop at talk distance from Radu returns the buzzbing", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @talk_stop, nil)

    assert eventually(fn -> Enum.take(objectives(id) || [], 4) == [1, 1, 1, 1] end, 3_000),
           inspect(objectives(id))
  end

  # The last step, "Listen to Radu" (7551), is a place step at its marker WorldLocation2 12971, 3 m west of Radu.
  test "after the return, listening to Radu at his marker finishes the steps", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)

    assert eventually(fn -> Enum.take(objectives(id) || [], 4) == [1, 1, 1, 1] end, 3_000),
           inspect(objectives(id))

    Instance.player_moved(zone, guid, @marker, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  # The first step speaks to the same unit (TalkTo 6637): walking past Radu does not do it.
  test "walking past Radu at the first step counts nothing", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0, 0, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)
    Process.sleep(1_000)
    assert objectives(id) == [0, 0, 0, 0, 0]
  end

  test "coming to Radu before the buzzbing is caught does not return it", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 0, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)
    Process.sleep(1_000)
    assert Enum.at(objectives(id), 3) == 0
  end

  test "the switch takes it out", %{id: id, zone: zone} do
    Application.put_env(:bezgelor_world, :show_and_tell_stand_in, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :show_and_tell_stand_in) end)
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)
    Process.sleep(1_000)
    assert Enum.at(objectives(id), 3) == 0
  end

  defp at(zone, id, progress) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @outside, character: [level: 15])
    Instance.player_moved(zone, guid, @outside, nil)
    guid
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
