defmodule BezgelorWorld.LiveEvents.MallRunZoneTest do
  @moduledoc """
  The SuperMall's run played from the greeter to the exit in a real zone instance, by one player on
  their own: the greeting at the greeter's marker, the Bargain Basement (the one finished station,
  forty Golden Plushies collected one by one), the Main Event (gather in the showroom, the four
  Proto-Turrets, the two Hyper-Bots, the Proto-Probe) and leaving. The run pays 35 ColdCash once, when
  the Main Event is won, and a second run in the same zone instance, with the turrets killed in the
  first, pays again and can be finished.

  Nothing in a run is done by a script operation instead of play: every unit is used or killed as a
  player does (`Instance.activate_unit/4`, `Instance.damage_creature/4`) and every gather is a move.
  What the test does not play is the bobbleheads and the four minutes (a run in time and without the
  optional objective is what is finished here), and the Ferris Wheel Heights.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @cold_cash 9

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @bargain_gather 4609
  @bargain_marker 49_199
  @plushies 4485
  @plushie 68_341
  @showroom_gather 4578
  @main 4577
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_302,
      scripts: [{:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil}],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # Wait for an objective to be in `status`, with what the run looked like when it was not.
  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  # The living units of a creature in the zone, with where they stand.
  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  # A player's kill: the damage of a player, with credit.
  defp kill(zone, player, unit), do: damage(zone, unit.entity.guid, player, 100_000_000)

  # Plays the Main Event's units as a player meets them: the turrets stand, the bots come when the
  # turrets are down, the probe when the bots are.
  defp clear_stage(zone, player, creatures, stage, count) do
    units =
      eventually(
        fn ->
          found = Enum.flat_map(creatures, &alive(zone, &1))
          length(found) >= count and found
        end,
        8_000
      ) ||
        flunk(
          "stage #{stage}: #{count} of #{inspect(creatures)} never stood: #{inspect(running(zone))}"
        )

    # Only the stage's own count of units is killed: a unit beyond it would be a second copy.
    assert length(units) == count,
           "stage #{stage}: #{length(units)} units stand, the stage counts #{count}"

    for unit <- units, do: kill(zone, player, unit)

    # (the last stage ends the run, which is then no longer a running one: its caller looks at that)
    if stage != 5062, do: await_status(zone, stage, :succeeded)
  end

  # The run from the entry to the Main Event's last kill, as one player plays it.
  defp play_run(zone, player) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)

    # The greeting: the greeter's marker.
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    # The Bargain Basement: the gather in front of the store, then forty plushies, each used where
    # it stands. A plushie shies away from a shopper, so the player goes to each one in turn.
    await_status(zone, @bargain_gather, :active)
    move(zone, player, wl(@bargain_marker))
    await_status(zone, @bargain_gather, :succeeded)
    await_status(zone, @plushies, :active)

    plushies = alive(zone, @plushie)
    assert length(plushies) >= 40, "only #{length(plushies)} Golden Plushies stand in the store"

    for unit <- Enum.take(plushies, 40) do
      move(zone, player, unit.entity.position)
      Instance.activate_unit(zone, player, unit.entity.guid, :plain)
    end

    await_status(zone, @plushies, :succeeded, 15_000)

    assert status(zone, 4608) == :succeeded,
           "the four minutes were not met: #{inspect(running(zone))}"

    # The Main Event: the gather in the showroom, then the stages one after the other.
    await_status(zone, @showroom_gather, :active)
    move(zone, player, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)

    clear_stage(zone, player, [@turret], 5060, 4)
    clear_stage(zone, player, @bots, 5061, 2)
    clear_stage(zone, player, [@probe], 5062, 1)

    assert eventually(fn -> running(zone) == nil end, 8_000) ||
             flunk("the Main Event's last kill did not end the run: #{inspect(running(zone))}")
  end

  defp leave(zone, player) do
    assert {:ok, _entity} = Instance.leave(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player")
  end

  setup do
    id = 975_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "one player alone plays the run from the greeter to the exit and is paid 35 once", %{
    id: id
  } do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    assert cold_cash(id) == 0

    play_run(zone, player)

    # The run is won, and what it pays arrives with it: the Main Event's 25 and the Bargain Basement's 10.
    assert eventually(fn -> cold_cash(id) == 35 end, 5_000) ||
             flunk("the run paid #{cold_cash(id)} ColdCash, not 35")

    # Leaving does not pay it again, and nothing is left running.
    leave(zone, player)
    assert cold_cash(id) == 35
    assert script_errors(zone) == []
  end

  test "a second run in the same zone has its turrets, can be finished, and pays again", %{id: id} do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 35 end, 5_000) ||
             flunk("the first run paid #{cold_cash(id)}")

    leave(zone, player)

    # Every turret of the first run is dead, and the instance does not bring them back by itself.
    assert alive(zone, @turret) == []

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 70 end, 5_000) ||
             flunk("the second run paid #{cold_cash(id) - 35} ColdCash, not 35")

    leave(zone, player)
    assert cold_cash(id) == 70
    assert script_errors(zone) == []
  end

  test "a player who stays in the mall after the run plays the next one in the same zone", %{
    id: id
  } do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 35 end, 5_000) ||
             flunk("the first run paid #{cold_cash(id)}")

    # Nobody left: the mall starts the next run by itself, and the same player finishes it too.
    assert alive(zone, @turret) == []
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 70 end, 5_000) ||
             flunk("the run after it paid #{cold_cash(id) - 35} ColdCash, not 35")

    assert script_errors(zone) == []
  end
end
