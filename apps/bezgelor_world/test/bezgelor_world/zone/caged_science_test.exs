defmodule BezgelorWorld.Zone.CagedScienceTest do
  @moduledoc """
  "Caged Science" (5261), objective 7647: open 4 Eldan Cage Panels (35249). The step is a checklist
  (PathSoldierActivate mode 1 or 2), one bit per panel's QuestChecklistIdx. The four designed panels
  carried no index, so every one was bit 0: after the first, all read as done and the player stayed at
  25 % (player report 1791; 8 holders, none past one panel, no completion).

  The panels stand inside Exo-Lab 14 by the Eldan Cages, where Jabbithole's users saw them (two pairs, 36 m apart),
  not at the lab's door on the surface (`Zone.ExoLab14SpawnsTest`), so the player walks to each one before using it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # designed_spawns.json, world 51, Exo-Lab 14: between the two pairs of Cage Panels.
  @panels {5172.0, -1224.9, -4208.5}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp panels(zone), do: creatures_of(zone, 35_249, @panels, 25.0)

  # Stand 1 m beside the panel, as a player who walked up to it.
  defp beside(%{entity: %{position: {x, y, z}}}), do: {x - 1.0, y, z}

  defp index(panel), do: Map.get(panel.spawn_def || %{}, :quest_checklist_idx) || 0

  test "the four panels have a bit each", %{zone: zone} do
    assert zone |> panels() |> Enum.map(&index/1) |> Enum.sort() == [0, 1, 2, 3]
  end

  test "opening all four finishes the quest, also from the stuck state", %{id: id, zone: zone} do
    # The holders' state: one panel (bit 0) counted.
    MemoryStore.save_quest(id, %{
      id: 5261,
      state: 1,
      flags: 2,
      objectives: [1],
      checklist: %{0 => 1},
      reset: nil
    })

    guid =
      enter(zone, connection(), id: id, position: @panels, character: [level: 15], health: 5_000)

    collect_packets(200)

    # The panel's activate spell (39244) is a 2 s cast: use each of the other three and let it finish.
    closed = Enum.reject(panels(zone), &(index(&1) == 0))
    assert length(closed) == 3, "the panels still share bit 0"

    for panel <- closed do
      Instance.player_relocated(zone, guid, beside(panel), {0.0, 0.0, 0.0})
      _ = Instance.info(zone)
      Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)
      Process.sleep(2_400)
      _ = Instance.info(zone)
      collect_packets(100)
    end

    assert %{objectives: [4], state: 2} = id |> MemoryStore.dump() |> get_in([:quests, 5261])
  end
end
