defmodule BezgelorWorld.Zone.BreachingSecurityTest do
  @moduledoc """
  "Breaching Security" (4828, Exile, level 13) played in world 51 from its first step to its last: use the Avatar
  Control Panel (7778), eliminate the Purifiers (6883: one of Purifier Mark I 21009 and Mark II 21571), use the panel
  again (7779). Two players reported that the enemies do not appear in Annihilator Control Room 14A, or stand outside
  at Exo-Site 14 (reports 1701 and 2429): the units stood at the objectives' map marker, the surface end of the shaft.

  Report 2824 (issue #2358): with the open-world event "Security Avatar Shutdown (Algoroc)" (245) running, the last
  step could not be done at all. The event spawns a unit of the same Avatar Control Panel on the room's own, where the
  quest's panel stands (0.05 m apart), and the client draws the two on top of each other.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @quest 4828
  # "Security Avatar Shutdown (Algoroc)": starts when a player comes within 100 m of the control room.
  @event 245
  @event_panel_objective 980
  @panel 22_115
  @purifiers [21_009, 21_571]
  # Relentless Strikes (Spell4Base).
  @warrior_builder 18_309
  # Where report 1701 was filed, in the control room, and the room's panel (WorldLocation2 16147).
  @reported {4982.5, -1224.6, -4194.0}
  @at_panel {5038.0, -1229.1, -4218.7}
  # The surface end of the shaft (WorldLocation2 37190), where report 2429 saw the units.
  @shaft_top {4872.0, -1063.5, -4229.0}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # The map scripts of world 51 as production binds them.
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp accept(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp purifiers(zone, at, range),
    do: Enum.flat_map(@purifiers, &creatures_of(zone, &1, at, range))

  defp join(zone, id, at),
    do:
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 15],
        health: 5_000_000,
        luck: false
      )

  defp use_panel(zone, guid) do
    Instance.player_moved(zone, guid, @at_panel, {0.0, 0.0, 0.0})
    [panel] = creatures_of(zone, @panel, @at_panel, 10.0)
    Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)
  end

  defp panels_at(zone), do: creatures_of(zone, @panel, @at_panel, 10.0)

  defp event(zone), do: public_events(zone)[@event]

  # The event's steps before the panel's: 978 and 979 (the Purifiers), 4681 and 4682 (the room's listens).
  defp open_event_panel_step(zone) do
    for objective <- [978, 979, 4_681, 4_682] do
      Instance.activity(zone, {:advance, @event, objective, 1})
      assert eventually(fn -> event(zone).objectives[objective] == 1 end, 4_000)
    end

    assert eventually(fn -> event(zone).objectives[@event_panel_objective] == 0 end, 4_000)
  end

  test "while the event runs, one panel stands in the room and its use counts for the quest too",
       %{id: id, zone: zone} do
    # 7779 is the step the report could not finish: the player has used the panel once and killed a Purifier.
    accept(id, [1, 1, 0])
    guid = join(zone, id, @at_panel)

    assert eventually(fn -> match?(%{status: :active}, event(zone)) end, 15_000),
           "the event did not start: #{inspect(event(zone))}"

    open_event_panel_step(zone)

    # The event's own panel would stand 0.05 m from the quest's: the zone keeps the one panel, which is both the
    # quest's panel and the event's objective 980 unit, so one use of it counts for both.
    assert [panel] = panels_at(zone)
    assert panel.entity.creature_id == @panel

    Instance.player_moved(zone, guid, @at_panel, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)

    assert eventually(fn -> quest(id).objectives == [1, 1, 1] end, 8_000),
           "the panel did not count for the quest: #{inspect(quest(id))}"

    assert eventually(fn -> event(zone).objectives[@event_panel_objective] == 1 end, 4_000),
           "the panel did not count for the event: #{inspect(event(zone))}"
  end

  test "the Purifiers are in the control room the player is sent to, none at the top of the shaft",
       %{zone: zone} do
    found =
      zone |> purifiers(@reported, 120.0) |> Enum.map(& &1.entity.creature_id) |> Enum.uniq()

    assert Enum.sort(found) == @purifiers
    assert purifiers(zone, @shaft_top, 60.0) == []
  end

  test "coming up to a Purifier does not eliminate it", %{id: id, zone: zone} do
    accept(id, [1, 0, 0])
    guid = join(zone, id, @at_panel)

    found = purifiers(zone, @at_panel, 120.0)
    assert length(found) >= 2

    for p <- found do
      {x, y, z} = p.entity.position
      Instance.player_moved(zone, guid, {x - 2.0, y, z}, {0.0, 0.0, 0.0})
      _ = Instance.info(zone)
    end

    Process.sleep(1_000)
    assert quest(id).objectives == [1, 0, 0]
  end

  test "panel, fight, panel: the player's own ability hurts a Purifier, it fights back, its death counts",
       %{id: id, zone: zone} do
    accept(id, [0, 0, 0])
    guid = join(zone, id, @at_panel)

    use_panel(zone, guid)

    assert eventually(fn -> quest(id).objectives == [1, 0, 0] end, 6_000),
           "the panel did not count: #{inspect(quest(id))}"

    [purifier | _] = creatures_of(zone, 21_571, @at_panel, 120.0)
    {x, y, z} = purifier.entity.position
    beside = {x + 3.0, y, z}
    Instance.player_moved(zone, guid, beside, {Telegraph.angle_to(beside, {x, y, z}), 0.0, 0.0})
    _ = Instance.info(zone)

    # The Warrior's builder, Relentless Strikes: the first strike, then the next of its three.
    target = purifier.entity.guid

    Instance.cast_spell(zone, guid, %{
      spell4_base_id: @warrior_builder,
      target_id: target,
      client_cast_id: 1
    })

    Process.sleep(1_200)

    Instance.cast_spell(zone, guid, %{
      spell4_base_id: @warrior_builder,
      target_id: target,
      client_cast_id: 2
    })

    assert eventually(
             fn ->
               Instance.get_creature(zone, target).entity.health < purifier.entity.max_health
             end,
             4_000
           ),
           "the player's ability did not hurt the Purifier"

    assert eventually(
             fn -> Instance.get_creature(zone, target).ai.target_guid == guid end,
             4_000
           ),
           "the Purifier does not fight back"

    damage(zone, target, guid, 10_000_000)

    assert eventually(fn -> quest(id).objectives == [1, 1, 0] end, 4_000),
           "the kill did not count: #{inspect(quest(id))}"

    use_panel(zone, guid)

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(id)) end, 8_000),
           "the second use of the panel did not count: #{inspect(quest(id))}"
  end
end
