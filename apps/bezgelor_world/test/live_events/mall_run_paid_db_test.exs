defmodule BezgelorWorld.LiveEvents.MallRunPaidDbTest do
  @moduledoc """
  A complete paid SuperMall run in a real zone instance, checked through the database: one character
  (a row of the characters table, its currency in `character_currencies`) plays the run from the
  greeter to the Main Event's last kill and leaves; ColdCash is read with `BezgelorDb.Inventory.money/1`
  before the run, after it, after leaving, and after a second run in a re-entered instance.

  The run is the zone test's: the greeting, the stations the run drew (each played by
  `BezgelorWorld.MallRunStations`), the Main Event's stages. The quest store is the database store for
  this test (`BezgelorWorld.Quest.DbStore`), so the pay is written where a live server writes it.
  Expected, with `pay` what a run of the definition's `run.finished` stations pays (the Main Event's
  amount and the station amount for each station drawn; 45 today): 0, then `pay` after the first run,
  `pay` after leaving, then `2 * pay` after the second run.
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorWorld.Zone.InstanceSupervisor
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorDb.Inventory
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Zone.Instance

  # A run plays up to five stations in a zone, and a test plays two runs.
  @moduletag timeout: 900_000

  @mall 3094
  @event 679
  @cold_cash 9

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @showroom_gather 4578
  @main 4577
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468

  setup do
    # A station that a run may draw but that no test can play fails here, by name.
    Stations.check!()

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
    definition = Stations.definition()
    pay = Stations.pay(definition, Stations.stations_in_run(definition))
    {:ok, character: character, pay: pay}
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_303,
      scripts: Stations.zone_scripts(),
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
    play_stations(zone, player, :all)
    await_status(zone, @showroom_gather, :active)
  end

  # The greeting, then the first `n` stations of the drawn run (`:all` of them), each when the run
  # comes to it. Returns the ids of the stations played.
  defp play_stations(zone, player, n) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)

    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    Stations.play_drawn(zone, player, [], n)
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
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player")
  end

  test "a complete run pays in the database, and a second run after leaving pays as much again",
       %{
         character: character,
         pay: pay
       } do
    id = character.id
    assert cold_cash(id) == 0

    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the first run paid #{cold_cash(id)} ColdCash in the database, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay, "leaving changed ColdCash to #{cold_cash(id)}"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 2 * pay end, 5_000) ||
             flunk("the second run left ColdCash at #{cold_cash(id)}, not #{2 * pay}")

    leave(zone, player)
    assert cold_cash(id) == 2 * pay
    assert script_errors(zone) == []
  end

  # The zone is stopped and started again as a server restart does: its run, its objectives and its
  # stations are the zone's own memory, and the instance comes back with nothing running.
  defp restart(_zone) do
    _ = InstanceSupervisor.stop_instance(@mall, 4_303)
    zone()
  end

  test "a restart between the end of a run and the next login keeps ColdCash and pays nothing twice",
       %{character: character, pay: pay} do
    id = character.id
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the run paid #{cold_cash(id)}, not #{pay}, before the restart")

    zone = restart(zone)
    assert cold_cash(id) == pay, "the restart changed ColdCash to #{cold_cash(id)}"

    # The next login: nothing is running, and nothing pays for the finished run.
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)
    assert status(zone, @showroom_gather) != :succeeded, "the finished run is still running"
    assert cold_cash(id) == pay, "the next login paid #{cold_cash(id)}, not #{pay}"
    leave(zone, player)
    assert cold_cash(id) == pay
    assert script_errors(zone) == []
  end

  test "a restart in the middle of a run pays nothing for it, and the next run is a fresh one",
       %{character: character, pay: pay} do
    id = character.id
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    [first_played] = play_stations(zone, player, 1)
    assert cold_cash(id) == 0

    zone = restart(zone)
    assert cold_cash(id) == 0, "a restart mid-run paid #{cold_cash(id)}"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)

    assert status(zone, first_played) != :succeeded,
           "the interrupted run's station carried over"

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the full run after the restart paid #{cold_cash(id)}, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay
    assert script_errors(zone) == []
  end

  test "leaving after the first station pays nothing, and re-entering starts a fresh run", %{
    character: character,
    pay: pay
  } do
    id = character.id
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    [first_played] = play_stations(zone, player, 1)
    assert cold_cash(id) == 0

    leave(zone, player)
    assert cold_cash(id) == 0, "leaving after a station paid #{cold_cash(id)}"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)
    assert status(zone, first_played) != :succeeded, "the left run's station carried over"

    play_run(zone, player)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the fresh run paid #{cold_cash(id)}, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay
    assert script_errors(zone) == []
  end
end
