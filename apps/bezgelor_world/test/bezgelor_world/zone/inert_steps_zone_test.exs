defmodule BezgelorWorld.Zone.InertStepsZoneTest do
  @moduledoc """
  Steps whose units a live client offers nothing on (`ObjectiveRules.inert_step?/2`), done in a zone by
  the movement a client does send (ClientEntityCommand positions):

    * "Listen to Elderoot" (Everything You Ever Wanted to Know 8784, Exile, level 4, Everstar Grove,
      QuestObjective 15740): coming up to Elderoot (36247), a tree of hit radius 75 that has nothing a
      client can press and no gossip (reports 277 and 279: nothing happens). A talk to him counts too
      (`ElderootTreeTest`), if the client sends one;
    * "Investigate the Ancient Tower" (The Tower 3667, Exile, level 3, Northern Wilds, 4770): being in
      its map marker (WorldLocation2 7778), at the Master Control Panel (11194).
    * "Check on Research Assistant Jayna" (Taken Away 4508, Galeras, 6159) after the three breaches.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # World 990: Elderoot bound to the map's tree (prop_bindings.json, prop 1616496), and the ground of
  # Elderoot Refuge below his face (`ElderootTreeTest`).
  @elderoot {-338.654, -909.635, -3263.055}
  @refuge {-370.0, -909.0, -3262.0}
  # World 426: WorldLocation2 7778, the marker of 4770, at the Master Control Panel 11194.
  @tower_marker {4146.543, -721.715, -5729.803}

  defp save(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  # A client's position updates, 0.875 m apart, from `from` to `to`.
  defp walk(zone, guid, {fx, fy, fz} = from, {tx, ty, tz} = to) do
    steps = max(1, ceil(distance(from, to) / 0.875))

    for i <- 1..steps do
      t = i / steps

      Instance.player_moved(
        zone,
        guid,
        {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)},
        nil
      )
    end

    _ = Instance.info(zone)
    :ok
  end

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "Listen to Elderoot: done on the platform below him, not from across the grove", %{id: id} do
    save(id, 8784, [0])
    zone = start_zone(world_id: 990, instance_id: 800_000 + System.unique_integer([:positive]))
    assert [_] = creatures_of(zone, 36_247, @elderoot, 0.1)

    {ex, ey, ez} = @elderoot
    far = {ex, ey, ez - 160.0}
    near_edge = {ex, ey, ez - 100.0}

    guid = enter(zone, connection(), id: id, position: far, character: [level: 4], health: 1_000)
    collect_packets(200)

    # 100 m from the tree: out of reach.
    walk(zone, guid, far, near_edge)
    assert objectives(id, 8784) == [0]

    # Into Elderoot Refuge, below his face, 31 m from the trunk.
    walk(zone, guid, near_edge, @refuge)
    assert objectives(id, 8784) == [1], "coming up to Elderoot did not count"
  end

  test "Taken Away: approaching Jayna after the three breaches credits only her step", %{id: id} do
    assert approach_jayna(id, [1, 1, 1, 0, 0, 0]) == [1, 1, 1, 1, 0, 0]
  end

  test "Taken Away: approaching Jayna before the western breach gives no credit", %{id: id} do
    assert approach_jayna(id, [1, 1, 0, 0, 0, 0]) == [1, 1, 0, 0, 0, 0]
  end

  # Issue 974: reports 1457 to 2645 stood at XAS Forward Camp with the three breaches done and "Check on
  # Research Assistant Jayna" (6159) at 0/1, on builds before the listed approach steps became the rule.
  # No configuration: the default server.
  test "Taken Away: coming up to Jayna counts on the default server (issue 974)", %{id: id} do
    save(id, 4508, [1, 1, 1, 0, 0, 0])
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    # Report 2539, 0 m from Jayna; report 1457 stood outside her reach.
    at_jayna = {5602.5, -1012.1, -2424.3}
    outside = {5619.4, -1013.1, -2426.4}
    assert [_] = creatures_of(zone, 16_595, at_jayna, 5.0)

    guid = enter(zone, connection(), id: id, position: outside, character: [level: 22])
    walk(zone, guid, outside, at_jayna)

    assert objectives(id, 4508) == [1, 1, 1, 1, 0, 0],
           "coming up to Research Assistant Jayna did not count"
  end

  defp approach_jayna(id, progress) do
    # The zone indexes listed approach units when it starts.
    previous = Application.fetch_env(:bezgelor_world, :inert_steps_listed)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :inert_steps_listed, value)
        :error -> Application.delete_env(:bezgelor_world, :inert_steps_listed)
      end
    end)

    Application.put_env(:bezgelor_world, :inert_steps_listed, true)
    save(id, 4508, progress)
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    # Reports 1457 and 1059, respectively, outside and inside Jayna's reach at XAS Forward Camp.
    outside = {5619.4, -1013.1, -2426.4}
    near = {5605.9, -1012.2, -2425.3}
    assert [_] = creatures_of(zone, 16_595, near, 5.0)

    guid = enter(zone, connection(), id: id, position: outside, character: [level: 20])
    midway = {5611.0, -1012.5, -2426.0}
    walk(zone, guid, outside, midway)
    assert objectives(id, 4508) == progress

    walk(zone, guid, midway, near)
    objectives(id, 4508)
  end

  test "Investigate the Ancient Tower: done in the marker at the Master Control Panel", %{id: id} do
    save(id, 3667, [0])
    zone = start_zone(world_id: 426, instance_id: 800_000 + System.unique_integer([:positive]))

    {mx, my, mz} = @tower_marker
    outside = {mx + 60.0, my, mz}

    guid =
      enter(zone, connection(), id: id, position: outside, character: [level: 3], health: 1_000)

    collect_packets(200)

    walk(zone, guid, outside, {mx + 30.0, my, mz})
    assert objectives(id, 3667) == [0]

    walk(zone, guid, {mx + 30.0, my, mz}, {mx + 2.0, my, mz})
    assert objectives(id, 3667) == [1], "the Ancient Tower's marker did not count"
  end
end
