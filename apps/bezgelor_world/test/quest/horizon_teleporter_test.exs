defmodule BezgelorWorld.Quest.HorizonTeleporterTest do
  @moduledoc """
  Reports 1151, 1844, 1935, 1983, 1995, 2113, 2131: "Horizon" (6959) stops at "Wait as the Teleporter is
  constructed" (QuestObjective 13760, sequential after the materials, 13759). Its only unit is the
  invisible "Building Teleporter" 36601 beside the materials; retail's wait was a server script. The
  step is done by being within 12 m of the construction (designed, docs/design/designed-values.md,
  Quests; switch `construction_wait_steps`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Spell.Unit

  @quest 6959
  @unit 36_601
  # Where report 1983 stood, 1 m from the materials.
  @reporter {1891.4, -737.0, -3405.6}
  # The top of the climb, 60 m from the construction.
  @away {1831.0, -737.0, -3406.0}
  # The seven reports' filed positions, each from where the player stood.
  @reported [
    {1151, {1883.2, -737.5, -3405.1}},
    {1844, {1901.5, -737.4, -3410.9}},
    {1935, {1898.6, -737.1, -3407.1}},
    {1983, {1891.4, -737.0, -3405.6}},
    {1995, {1891.9, -737.1, -3401.3}},
    {2113, {1883.6, -737.4, -3404.7}},
    {2131, {1885.1, -737.3, -3406.8}}
  ]
  # 13 m east of the unit, beyond the 12 m reach and the unit's 0.3 m hit radius.
  @beyond {1904.673, -737.044, -3406.384}

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 846_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "being by the construction finishes it, once the materials are in", %{id: id, zone: zone} do
    seed(id, [1, 1, 1, 1, 0])
    guid = enter(zone, connection(), id: id, position: @away, character: [level: 13])
    Instance.player_moved(zone, guid, @away, nil)
    Process.sleep(500)
    assert objectives(id) == [1, 1, 1, 1, 0]

    Instance.player_moved(zone, guid, @reporter, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  test "standing where each report stood finishes the wait", %{zone: zone} do
    for {report, position} <- @reported do
      id = 75_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      seed(id, [1, 1, 1, 1, 0])
      guid = enter(zone, connection(), id: id, position: @away, character: [level: 13])
      Instance.player_moved(zone, guid, position, nil)

      assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 3_000),
             "report #{report}: #{inspect(objectives(id))}"
    end
  end

  test "beyond the 12 m reach it stays open, and coming in still finishes it",
       %{id: id, zone: zone} do
    seed(id, [1, 1, 1, 1, 0])
    guid = enter(zone, connection(), id: id, position: @away, character: [level: 13])
    Instance.player_moved(zone, guid, @beyond, nil)
    Process.sleep(1_000)
    assert objectives(id) == [1, 1, 1, 1, 0]

    Instance.player_moved(zone, guid, @reporter, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  test "not before the materials are used", %{id: id, zone: zone} do
    seed(id, [1, 1, 1, 0, 0])
    guid = enter(zone, connection(), id: id, position: @away, character: [level: 13])
    Instance.player_moved(zone, guid, @reporter, nil)
    Process.sleep(1_000)
    assert objectives(id) == [1, 1, 1, 0, 0]
  end

  test "the reach is the construction's alone: another approach unit keeps 4 m" do
    Application.put_env(:bezgelor_world, :inert_steps_listed, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :inert_steps_listed) end)
    # Jayna 16595 (Taken Away 6159), a listed approach unit.
    assert ObjectiveRules.approach_radius(16_595) == Unit.hit_radius(16_595) + 4.0
    assert ObjectiveRules.approach_radius(@unit) == Unit.hit_radius(@unit) + 12.0
  end

  test "the switch takes it out" do
    assert ObjectiveRules.approach_unit?(@unit)
    Application.put_env(:bezgelor_world, :construction_wait_steps, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :construction_wait_steps) end)
    refute ObjectiveRules.approach_unit?(@unit)
    assert ObjectiveRules.approach_radius(@unit) == nil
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

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
