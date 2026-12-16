defmodule BezgelorWorld.Quest.CapturingIntelTest do
  @moduledoc """
  GitHub #1078: "Capturing Intel" (4925, Galeras, The Ravaged Front). Its one step, "Weaken and capture the
  Crimson Airman near his Crash Site" (QuestObjective 6958: KillCreature, data 18594 = the Crimson Airman, count 1,
  TargetGroup 0, marker WorldLocation2 13588), was reported with the airman missing at the marker and with credit
  for killing ordinary troops. The airman has one captured spawn (world 51), 29 m west of the marker; the troops
  around the crash site are Crimson Legion Fodder 17539, Dominion Spiderbot 18901 and Dominion Blasterbot 47895.

  These pass on main and on the reported builds' data: the airman stands at his spawn and is shown to a player at
  the marker, defeating him counts, and the troops do not. He is a hostile Dominion soldier among the troops, and a
  Superior (Creature2Difficulty 5), so after anyone defeats him he is away for 90 to 150 s (`Zone.Respawn`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 4925
  @airman 18_594
  # WorldLocation2 13588 (the Crash Site marker; report 1980 stood on it) and a spot well away from it.
  @marker {4764.974, -877.775, -2245.029}
  @away {4600.0, -846.8, -2340.0}
  # The captured spawn of the airman.
  @airman_at {4737.395, -877.3209, -2235.004}
  # Ordinary Dominion troops at the crash site.
  @troops [17_539, 18_901, 47_895]

  setup do
    id = 77_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 862_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "the airman stands at his crash site and a player at the marker is shown him", %{
    id: id,
    zone: zone
  } do
    guid = at_marker(zone, id, [0])

    assert [%{entity: %{guid: airman}} = c] =
             eventually(fn -> nonempty(creatures_of(zone, @airman, @airman_at, 5.0)) end, 3_000)

    assert c.entity.health > 0
    refute MapSet.member?(Instance.hidden_units(zone, guid), airman)
  end

  test "defeating the airman captures him", %{id: id, zone: zone} do
    guid = at_marker(zone, id, [0])

    [%{entity: %{guid: airman}}] =
      eventually(fn -> nonempty(creatures_of(zone, @airman, @airman_at, 5.0)) end, 3_000)

    damage(zone, airman, guid, 100_000_000)
    assert eventually(fn -> objectives(id) == [1] end, 3_000), inspect(objectives(id))
  end

  test "killing the ordinary troops at the crash site gives no credit", %{id: id, zone: zone} do
    guid = at_marker(zone, id, [0])

    troops =
      eventually(
        fn -> nonempty(Enum.flat_map(@troops, &creatures_of(zone, &1, @marker, 80.0))) end,
        3_000
      )

    assert troops != false
    for t <- troops, do: damage(zone, t.entity.guid, guid, 100_000_000)
    Process.sleep(1_000)
    assert objectives(id) == [0]
  end

  defp nonempty([]), do: false
  defp nonempty(list), do: list

  defp at_marker(zone, id, progress) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @away, character: [level: 15])
    Instance.player_moved(zone, guid, @marker, nil)
    guid
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
