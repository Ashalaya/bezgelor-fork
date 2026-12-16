defmodule BezgelorWorld.Quest.FocusOfAirTest do
  @moduledoc """
  "The Focus of Air" (5014), Thayd (reports 1546, 1944, 2110: "the quest is blocked", objective 7169 at 0/1).
  The player presses a button on the Scan Uplink Control Panel (Creature2 19727, `questIdGiven00` 5014,
  captured in Thayd at 4181, -804, -2365) and Sera Melfield runs off to the Hologram Base: "Follow Sera
  Melfield to the Hologram Base" (QuestObjective 7169, ActivateEntity). Her walking copy is Creature2 19720
  (visibility prerequisite 40256: quest 5014 neither achieved nor completed), her copy at the Hologram Base
  19728 (prerequisite 40257: achieved or completed), the quest's receiver.

  The route is Spline2 6129 (`escort_routes.json`), from beside the panel to the receiver location
  (WorldLocation2 16303). The test takes the quest the normal way, at the panel, and follows her there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @quest 5014
  @objective 7169
  @panel 19_727
  @walker 19_720
  @receiver 19_728
  @panel_at {4181.107, -803.5094, -2365.297}
  # Where report 1546's player stood, quest accepted and the step at 0/1: by the Hologram Base, 38 m from
  # where her walk ends and 109 m from where it starts.
  @report_1546_at {4266.0, -814.8, -2432.0}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {key, value} <- [escort_speed: 40.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    zone =
      start_zone(
        world_id: 51,
        instance_id: 850_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], BezgelorWorld.Scripts.Escorts, %{world_id: 51, slug: {:escorts, 51}}}
        ]
      )

    {:ok, route} = Escorts.route(@objective)
    {:ok, id: id, zone: zone, route: route}
  end

  test "take the quest at the panel, follow Sera Melfield to the Hologram Base, hand it in to her there",
       %{id: id, zone: zone, route: route} do
    assert %{quest_id: @quest, creature_id: @walker, kind: :escort} = route

    {x, y, z} = @panel_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 14, faction_id: 167, race: 1]
      )

    # Before the quest her copy at the Hologram Base is out of view (prerequisite 40257).
    assert [%{entity: %{guid: receiver}}] =
             creatures_of(zone, @receiver, List.last(route.points), 10.0),
           "no Sera Melfield at the Hologram Base"

    assert eventually(fn -> receiver in Instance.hidden_units(zone, guid) end, 3_000)

    # The panel stands in Thayd and gives the quest.
    assert [%{entity: %{guid: panel}}] = creatures_of(zone, @panel, @panel_at, 5.0)
    Instance.entity_interact(zone, guid, panel)
    Instance.quest_accept(zone, guid, @quest)
    assert eventually(fn -> state(id) == 1 end, 3_000), "accepted: #{inspect(quest(id))}"

    # Sera Melfield appears beside the panel and runs off to the Hologram Base.
    assert eventually(fn -> walkers(zone, route) != [] end, 3_000),
           "no Sera Melfield (#{@walker}) walks from the panel"

    [sera] = walkers(zone, route)

    refute sera in Instance.hidden_units(zone, guid),
           "her walking copy is out of the player's view"

    follow(zone, guid, sera, route)

    assert eventually(fn -> state(id) == 2 end, 5_000),
           "following her to the Hologram Base completes the step: #{inspect(quest(id))}"

    # At the Hologram Base she takes the quest back.
    at = List.last(route.points)

    assert eventually(fn -> receiver not in Instance.hidden_units(zone, guid) end, 3_000),
           "her copy at the Hologram Base is out of the player's view"

    Instance.player_moved(zone, guid, at, nil)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    assert eventually(fn -> state(id) == 3 end, 3_000), "handed in: #{inspect(quest(id))}"
  end

  test "the player runs ahead to the Hologram Base: she does not wait behind them, she goes on and arrives",
       %{id: id, zone: zone, route: route} do
    {x, y, z} = @panel_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 14, faction_id: 167, race: 1]
      )

    [%{entity: %{guid: panel}}] = creatures_of(zone, @panel, @panel_at, 5.0)
    Instance.entity_interact(zone, guid, panel)
    Instance.quest_accept(zone, guid, @quest)
    assert eventually(fn -> walkers(zone, route) != [] end, 3_000)

    # The quest's marker is at the Hologram Base (WorldLocation2 16303); the player goes there at once, ahead
    # of her, and stays.
    Instance.player_moved(zone, guid, @report_1546_at, nil)

    assert eventually(fn -> state(id) == 2 end, 10_000),
           "she reaches the Hologram Base: #{inspect(quest(id))}, walkers #{inspect(walkers(zone, route))}"
  end

  test "a player who took the quest and goes straight to the Hologram Base, never at the panel: Sera Melfield sets off from the panel, walks in to them, the step completes",
       %{id: id, zone: zone, route: route} do
    at = List.last(route.points)
    {x, y, z} = at

    # In the quest log with the step open (taken earlier, away from the panel), standing at the marker.
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 14, faction_id: 167, race: 1]
      )

    assert flat(at, hd(route.points)) > Escorts.start_range() + 10.0
    assert walkers(zone, route) == []

    Instance.quest_accept(zone, guid, @quest)
    assert eventually(fn -> state(id) == 1 end, 3_000), "accepted: #{inspect(quest(id))}"

    # She appears at the panel (the route's start), not at the player.
    assert eventually(fn -> walkers(zone, route) != [] end, 3_000),
           "no Sera Melfield (#{@walker}) sets off for a player at the Hologram Base"

    [sera] = walkers(zone, route)
    assert {:ok, p} = position(zone, sera)
    assert flat(p, at) > 40.0, "she did not appear at the player: #{inspect(p)}"

    # Only the one copy, however long the player stands there.
    Process.sleep(500)
    assert [^sera] = walkers(zone, route)

    assert eventually(fn -> state(id) == 2 end, 10_000),
           "she walks in and arrives: #{inspect(quest(id))}, walkers #{inspect(walkers(zone, route))}"
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
  defp state(id), do: (quest(id) || %{})[:state]

  defp walkers(zone, route),
    do: for(c <- creatures_of(zone, @walker, hd(route.points), 1_000.0), do: c.entity.guid)

  defp position(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{position: p}} -> {:ok, p}
      _ -> :error
    end
  end

  # Keep the player beside her until she reaches the route's end.
  defp follow(zone, guid, unit, route, tries \\ 100) do
    last = List.last(route.points)

    case position(zone, unit) do
      {:ok, p} ->
        Instance.player_moved(zone, guid, p, nil)

        if flat(p, last) > 1.0 and tries > 0 do
          Process.sleep(100)
          follow(zone, guid, unit, route, tries - 1)
        else
          Instance.player_moved(zone, guid, last, nil)
        end

      :error ->
        :ok
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
