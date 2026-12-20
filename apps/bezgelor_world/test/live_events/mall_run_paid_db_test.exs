defmodule BezgelorWorld.LiveEvents.MallRunPaidDbTest.Steps do
  @moduledoc false
  # Succeeds a step the test names (the Ferris Wheel station's captures, as in the zone test).
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.MallRunPaidDbTest do
  @moduledoc """
  A complete paid SuperMall run in a real zone instance, checked through the database: one character
  (a row of the characters table, its currency in `character_currencies`) plays the run from the
  greeter to the Main Event's last kill and leaves; ColdCash is read with `BezgelorDb.Inventory.money/1`
  before the run, after it, after leaving, and after a second run in a re-entered instance.

  The run is the zone test's: the greeting, the Bargain Basement's forty plushies, the Ferris Wheel
  Heights' gather and captures, the Main Event's stages. The quest store is the database store for
  this test (`BezgelorWorld.Quest.DbStore`), so the pay is written where a live server writes it.
  Expected: 0, then 45 after the first run, 45 after leaving, then 90 after the second run.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorWorld.Zone.InstanceSupervisor
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorDb.Inventory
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

  setup do
    # The zone's writes and the test's are one database connection, shared as the mall's own tests share it.
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})

    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {_account, character} = account_with_character(%{})
    {:ok, character: character}
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_303,
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.MallRunPaidDbTest.Steps, nil}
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

  # ColdCash as the database holds it for the character.
  defp cold_cash(character_id), do: Map.get(Inventory.money(character_id), @cold_cash, 0)

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp kill(zone, player, unit), do: damage(zone, unit.entity.guid, player, 100_000_000)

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

    assert length(units) == count,
           "stage #{stage}: #{length(units)} units stand, the stage counts #{count}"

    for unit <- units, do: kill(zone, player, unit)

    if stage != 5062, do: await_status(zone, stage, :succeeded)
  end

  defp play_run(zone, player) do
    play_until_showroom(zone, player)
    play_main_event(zone, player)
  end

  defp play_until_showroom(zone, player) do
    play_stations(zone, player, 2)
    await_status(zone, @showroom_gather, :active)
  end

  # The greeting, then the first `n` stations of the drawn run, each when the run comes to it.
  defp play_stations(zone, player, n) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)

    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    stations =
      for [first | _] <- running(zone).run.sequence,
          first in [@bargain_gather, @ferris_gather],
          do: first

    assert Enum.sort(stations) == [@ferris_gather, @bargain_gather], "drawn: #{inspect(stations)}"

    for station <- Enum.take(stations, n) do
      case station do
        @bargain_gather -> play_bargain(zone, player)
        @ferris_gather -> play_ferris(zone, player)
      end
    end
  end

  defp play_bargain(zone, player) do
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
    assert status(zone, 4608) == :succeeded, "the four minutes were not met"
  end

  defp play_ferris(zone, player) do
    await_status(zone, @ferris_gather, :active)
    move(zone, player, wl(@ferris_marker))
    await_status(zone, @ferris_gather, :succeeded)
    await_status(zone, @ferris_captures, :active)

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_captures}])
    await_status(zone, @ferris_captures, :succeeded)
  end

  defp play_main_event(zone, player) do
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

  test "a complete run pays 45 in the database, and a second run after leaving pays 45 more", %{
    character: character
  } do
    id = character.id
    assert cold_cash(id) == 0

    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the first run paid #{cold_cash(id)} ColdCash in the database, not 45")

    leave(zone, player)
    assert cold_cash(id) == 45, "leaving changed ColdCash to #{cold_cash(id)}"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 90 end, 5_000) ||
             flunk("the second run left ColdCash at #{cold_cash(id)}, not 90")

    leave(zone, player)
    assert cold_cash(id) == 90
    assert script_errors(zone) == []
  end

  # The zone is stopped and started again as a server restart does: its run, its objectives and its
  # stations are the zone's own memory, and the instance comes back with nothing running.
  defp restart(_zone) do
    _ = InstanceSupervisor.stop_instance(@mall, 4_303)
    zone()
  end

  test "a restart between the end of a run and the next login keeps ColdCash and pays nothing twice",
       %{character: character} do
    id = character.id
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the run paid #{cold_cash(id)}, not 45, before the restart")

    zone = restart(zone)
    assert cold_cash(id) == 45, "the restart changed ColdCash to #{cold_cash(id)}"

    # The next login: nothing is running, and nothing pays for the finished run.
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)
    assert status(zone, @showroom_gather) != :succeeded, "the finished run is still running"
    assert cold_cash(id) == 45, "the next login paid #{cold_cash(id)}, not 45"
    leave(zone, player)
    assert cold_cash(id) == 45
    assert script_errors(zone) == []
  end

  test "a restart in the middle of a run pays nothing for it, and the next run is a fresh one",
       %{character: character} do
    id = character.id
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_stations(zone, player, 1)
    assert cold_cash(id) == 0

    zone = restart(zone)
    assert cold_cash(id) == 0, "a restart mid-run paid #{cold_cash(id)}"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)

    assert status(zone, @bargain_gather) != :succeeded,
           "the interrupted run's station carried over"

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the full run after the restart paid #{cold_cash(id)}, not 45")

    leave(zone, player)
    assert cold_cash(id) == 45
    assert script_errors(zone) == []
  end

  test "leaving after the first station pays nothing, and re-entering starts a fresh run", %{
    character: character
  } do
    id = character.id
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_stations(zone, player, 1)
    assert cold_cash(id) == 0

    leave(zone, player)
    assert cold_cash(id) == 0, "leaving after a station paid #{cold_cash(id)}"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)
    assert status(zone, @bargain_gather) != :succeeded, "the left run's station carried over"

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 45 end, 5_000) ||
             flunk("the fresh run paid #{cold_cash(id)}, not 45")

    leave(zone, player)
    assert cold_cash(id) == 45
    assert script_errors(zone) == []
  end
end
