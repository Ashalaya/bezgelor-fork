defmodule BezgelorWorld.Quest.TrialOfPurityTest do
  @moduledoc """
  Reports 617, 936, 1839: "Trial of Purity" (6341), "Stand in the Flames of the Righteous"
  (QuestObjective 9749, sequential after igniting them, 18108, on the same unit 40448) did not count
  for a player standing in them: the server only counted a second use. Standing in the lit flames now
  counts (designed, docs/design/designed-values.md, Quests; switch `stand_in_steps`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 6341
  # Where report 1839 stood, in the flames (WorldLocation2 32412 is at 1411.7, -723.6, -2035.1).
  @in_flames {1411.4, -722.1, -2035.5}
  @outside {1421.0, -723.0, -2035.0}

  setup do
    id = 75_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 22, instance_id: 848_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "standing in the lit flames counts", %{id: id, zone: zone} do
    guid = at(zone, id, [12, 1, 0])
    Instance.player_moved(zone, guid, @in_flames, nil)
    assert eventually(fn -> objectives(id) == [12, 1, 1] end, 3_000), inspect(objectives(id))
  end

  test "igniting inside counts at once and keeps the bowl visible", %{id: id, zone: zone} do
    guid = at(zone, id, [12, 0, 0])
    Instance.player_moved(zone, guid, @in_flames, nil)
    flames = ignite(zone, guid)
    assert eventually(fn -> objectives(id) == [12, 1, 1] end, 5_000), inspect(objectives(id))
    refute flames in Instance.hidden_units(zone, guid)
  end

  test "lighting the flames from outside still requires walking in", %{id: id, zone: zone} do
    guid = at(zone, id, [12, 0, 0])
    # Within casting range, just beyond the flames' 4.25 m radius.
    Instance.player_moved(zone, guid, {1416.2, -723.5, -2035.1}, nil)
    flames = ignite(zone, guid)
    await_packet(:server_quest_objective_update, 5_000)
    Instance.info(zone)
    assert objectives(id) == [12, 1, 0]

    Instance.player_moved(zone, guid, @in_flames, nil)
    assert eventually(fn -> objectives(id) == [12, 1, 1] end, 3_000), inspect(objectives(id))
    refute flames in Instance.hidden_units(zone, guid)
  end

  test "walking through them does not light them", %{id: id, zone: zone} do
    guid = at(zone, id, [12, 0, 0])
    Instance.player_moved(zone, guid, @in_flames, nil)
    Process.sleep(1_000)
    assert objectives(id) == [12, 0, 0]
  end

  test "the switch takes it out", %{id: id, zone: zone} do
    Application.put_env(:bezgelor_world, :stand_in_steps, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :stand_in_steps) end)
    guid = at(zone, id, [12, 1, 0])
    Instance.player_moved(zone, guid, @in_flames, nil)
    Process.sleep(1_000)
    assert objectives(id) == [12, 1, 0]
  end

  defp ignite(zone, guid) do
    flames =
      zone
      |> Instance.creatures_in_range(@in_flames, 3.0)
      |> Enum.find(&(&1.entity.creature_id == 40_448))

    assert flames
    Instance.activate_unit(zone, guid, flames.entity.guid, :cast, 1)
    flames.entity.guid
  end

  defp at(zone, id, progress) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @outside, character: [level: 32])
    Instance.player_moved(zone, guid, @outside, nil)
    guid
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
