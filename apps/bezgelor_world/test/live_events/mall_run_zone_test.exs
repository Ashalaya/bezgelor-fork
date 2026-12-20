defmodule BezgelorWorld.LiveEvents.MallRunZoneTest.Steps do
  @moduledoc false
  # Succeeds a step the test names, as the Ferris Wheel station's own test does: the station's 20
  # captures carry a 4 s cooldown each and are played in `winterfest_ferris_wheel_station_test.exs`.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.MallRunZoneTest do
  @moduledoc """
  The SuperMall's run played from the greeter to the exit in a real zone instance, by one player on
  their own: the greeting at the greeter's marker, the two finished stations in the order the run
  drew them (the Bargain Basement, forty Golden Plushies collected one by one; the Ferris Wheel
  Heights, the gather at its marker), the Main Event (gather in the showroom, the four
  Proto-Turrets, the two Hyper-Bots, the Proto-Probe) and leaving. The run pays 45 ColdCash once,
  when the Main Event is won (25 and 10 for each station), and a second run in the same zone
  instance, with the turrets killed in the first, pays again and can be finished.

  Nothing in a run is done by a script operation instead of play: every unit is used or killed as a
  player does (`Instance.activate_unit/4`, `Instance.damage_creature/4`) and every gather is a move.
  What the test does not play is the bobbleheads, the four minutes (a run in time and without the
  optional objectives is what is finished here) and the Ferris Wheel's twenty captures: the station's
  gather is a walk to its marker, and its capture step is named to the zone like the steps of the
  station's own test, which plays the captures and the nests.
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
  @ferris_gather 4567
  @ferris_marker 49_035
  @ferris_captures 4566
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
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.MallRunZoneTest.Steps, nil}
      ],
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
  defp play_run(zone, player, others \\ []) do
    play_until_showroom(zone, player, others)
    play_main_event(zone, player, others)
  end

  # A gather counts the members standing in its area: all of the group go to the marker.
  defp gather(zone, players, position), do: for(p <- players, do: move(zone, p, position))

  # The greeting and the stations in their drawn order, then up to the showroom's gather (not yet done).
  defp play_until_showroom(zone, player, others \\ []) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)

    # The greeting: the greeter's marker.
    gather(zone, [player | others], wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    # The stations, each when the run comes to it: the drawn order is the run's sequence.
    stations =
      for [first | _] <- drawn_sequence(zone),
          first in [@bargain_gather, @ferris_gather],
          do: first

    assert Enum.sort(stations) == [@ferris_gather, @bargain_gather], "drawn: #{inspect(stations)}"

    for station <- stations do
      case station do
        @bargain_gather -> play_bargain(zone, player, others)
        @ferris_gather -> play_ferris(zone, player, others)
      end
    end

    await_status(zone, @showroom_gather, :active)
  end

  defp drawn_sequence(zone), do: running(zone).run.sequence

  # The Bargain Basement: the gather in front of the store, then forty plushies, each used where
  # it stands. A plushie shies away from a shopper, so the player goes to each one in turn.
  defp play_bargain(zone, player, others) do
    await_status(zone, @bargain_gather, :active)
    gather(zone, [player | others], wl(@bargain_marker))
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
  end

  # The Ferris Wheel Heights: the gather at its marker opens the station's objectives; the capture
  # step is named to the zone (see the module's note).
  defp play_ferris(zone, player, others) do
    await_status(zone, @ferris_gather, :active)
    gather(zone, [player | others], wl(@ferris_marker))
    await_status(zone, @ferris_gather, :succeeded)
    await_status(zone, @ferris_captures, :active)

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_captures}])
    await_status(zone, @ferris_captures, :succeeded)
  end

  # The showroom's gather, then the stages one after the other, to the probe's death.
  defp play_main_event(zone, player, others \\ []) do
    gather(zone, [player | others], wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)

    clear_stage(zone, player, [@turret], 5060, 4)
    clear_stage(zone, player, @bots, 5061, 2)
    clear_stage(zone, player, [@probe], 5062, 1)

    assert eventually(fn -> running(zone) == nil end, 8_000) ||
             flunk("the Main Event's last kill did not end the run: #{inspect(running(zone))}")
  end

  # Another player of the test, with a store of their own.
  defp another_player(zone, n) do
    id = 975_900_000 + n * 1_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])}
  end

  # One of several players leaves: the run goes on for the rest.
  defp leave_only(zone, player) do
    assert {:ok, _entity} = Instance.leave(zone, player)
    _ = Instance.info(zone)
    assert running(zone) != nil, "the run ended with one player still in the mall"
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

  test "one player alone plays the run from the greeter to the exit and is paid 45 once", %{
    id: id
  } do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    assert cold_cash(id) == 0

    play_run(zone, player)

    # The run is won, and what it pays arrives with it: the Main Event's 25 and 10 for each of the two stations.
    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the run paid #{cold_cash(id)} ColdCash, not 45")

    # Leaving does not pay it again, and nothing is left running.
    leave(zone, player)
    assert cold_cash(id) == 45
    assert script_errors(zone) == []
  end

  # The level rule (BezgelorWorld.LevelScaling): a level 10 is boosted to 50 in the mall, and the run
  # still pays its ColdCash (45, the Main Event's 25 and the two stations' 10 each), once.
  test "a boosted level 10 plays the run and is paid 45 ColdCash once", %{id: id} do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 10])
    assert cold_cash(id) == 0
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the boosted run paid #{cold_cash(id)} ColdCash, not 45")

    leave(zone, player)
    assert cold_cash(id) == 45
    assert script_errors(zone) == []
  end

  # The unboosted control: a real level 50 is not boosted and is paid the same 45 ColdCash once.
  test "a real level 50 (not boosted) plays the run and is paid the same 45 ColdCash once", %{
    id: id
  } do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
    assert cold_cash(id) == 0
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the unboosted run paid #{cold_cash(id)} ColdCash, not 45")

    leave(zone, player)
    assert cold_cash(id) == 45
  end

  test "a second run in the same zone has its turrets, can be finished, and pays again", %{id: id} do
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the first run paid #{cold_cash(id)}")

    leave(zone, player)

    # Every turret of the first run is dead, and the instance does not bring them back by itself.
    assert alive(zone, @turret) == []

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 90 end, 5_000) ||
             flunk("the second run paid #{cold_cash(id) - 45} ColdCash, not 45")

    leave(zone, player)
    assert cold_cash(id) == 90
    assert script_errors(zone) == []
  end

  test "a group of three is paid 45 each, once", %{id: id} do
    zone = zone()
    a = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    {id_b, b} = another_player(zone, 1)
    {id_c, c} = another_player(zone, 2)

    # One of the three plays the run; the others stand in the mall, members of it.
    play_run(zone, a, [b, c])

    for who <- [id, id_b, id_c] do
      assert eventually(fn -> cold_cash(who) == 45 end, 5_000) ||
               flunk("player #{who} was paid #{cold_cash(who)}, not 45")
    end

    Process.sleep(500)
    assert Enum.map([id, id_b, id_c], &cold_cash/1) == [45, 45, 45]
    assert script_errors(zone) == []
  end

  test "a late arrival is paid for the Main Event only, and someone who left earlier is paid nothing",
       %{id: id} do
    zone = zone()
    a = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    {id_leaver, leaver} = another_player(zone, 1)

    play_until_showroom(zone, a, [leaver])

    # One leaves after the stations, another arrives for the showroom.
    leave_only(zone, leaver)
    {id_late, late} = another_player(zone, 2)

    play_main_event(zone, a, [late])

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the player who played it was paid #{cold_cash(id)}, not 45")

    assert eventually(fn -> cold_cash(id_late) == 25 end, 5_000) ||
             flunk("the late arrival was paid #{cold_cash(id_late)}, not 25")

    assert cold_cash(id_leaver) == 0, "someone who left before the end was paid"
    assert script_errors(zone) == []
  end
end
