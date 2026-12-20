defmodule BezgelorWorld.LiveEvents.WinterfestStationRecoveryTest do
  @moduledoc """
  What ordinary play can do to a station of the SuperMall's run, and how the station comes back from it without
  a game master: a shopper who never comes to a gather, slanks that were killed instead of caught, and a golden
  plushie that is gone.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorCore.TimeScale
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Scripts.Winterfest.{FerrisWheel, Gathers}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @mall 3094
  @event 679
  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197

  @ferris 4567
  @ferris_marker 49_035
  @captures 4566
  @slanks [68_121, 72_562]
  @throw 77_191

  @basement 4609
  @basement_marker 49_199
  @plushies 4485
  @plushie 68_341

  defp zone(station) do
    start_zone(
      world_id: @mall,
      instance_id: 4_305,
      public_events: [Stations.with_finished(Stations.definition(), [station])],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], Gathers, nil},
        {:map, [@mall], FerrisWheel, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp shopper(zone),
    do: enter(zone, connection(), position: wl(@entry), character: [level: 50])

  defp objective(zone, id) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
    |> Map.get(:objective_states)
    |> Enum.find(&(&1.id == id))
  end

  defp status(zone, id), do: objective(zone, id).status
  defp count(zone, id), do: objective(zone, id).count

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk("objective #{id} is #{inspect(objective(zone, id))}, not #{status}")
  end

  defp alive(zone, ids) do
    for id <- ids,
        c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
        c.ai.state != :dead and (c.entity.health || 0) > 0,
        do: c
  end

  # One shopper alone, up to the open station.
  defp open(zone, player, gather, marker) do
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, gather, :active)
    move(zone, player, wl(marker))
    await_status(zone, gather, :succeeded)
  end

  defp kill_all(zone, player, ids) do
    for unit <- alive(zone, ids), do: damage(zone, unit.entity.guid, player, 100_000_000)
    assert eventually(fn -> alive(zone, ids) == [] end, 3_000)
  end

  test "a gather goes on without the shopper who never comes, once the others have waited a minute" do
    zone = zone(@basement)
    here = shopper(zone)
    _idle = shopper(zone)
    await_status(zone, @greeter, :active)

    # Nobody at the marker: nothing is waited for.
    assert :ok = trigger(zone, "Gathers", :on_timer, [{:gather, @greeter}, Gathers.patience_s()])
    assert status(zone, @greeter) == :active

    move(zone, here, wl(@greeter_marker))
    assert eventually(fn -> count(zone, @greeter) == 1 end, 5_000)
    assert objective(zone, @greeter).required == 2

    # The others are given their time, and no more than that.
    started = System.monotonic_time(:millisecond)
    wait_ms = Gathers.patience_s() * 1_000
    await_status(zone, @greeter, :succeeded, wait_ms + 20_000)
    waited = System.monotonic_time(:millisecond) - started
    assert waited >= wait_ms - 5_000, "the gather waited only #{waited} ms"

    await_status(zone, @basement, :active)
    assert script_errors(zone) == []
  end

  test "killed slanks are back when the station opens, and again when the last one is killed in it" do
    zone = zone(@ferris)
    player = shopper(zone)
    await_status(zone, @greeter, :active)
    placed = length(alive(zone, @slanks))
    assert placed == 24

    # Killed on the way, before the station's turn.
    kill_all(zone, player, @slanks)
    open(zone, player, @ferris, @ferris_marker)
    await_status(zone, @captures, :active)
    assert length(alive(zone, @slanks)) == placed

    # Killed while they should be caught.
    kill_all(zone, player, @slanks)
    assert status(zone, @captures) == :active

    assert eventually(fn -> length(alive(zone, @slanks)) == placed end, 15_000),
           "#{length(alive(zone, @slanks))} slanks stand 15 s after the last one died"

    # One that came back is caught like any other.
    [slank | _] = alive(zone, @slanks)
    move(zone, player, slank.entity.position)

    assert eventually(
             fn ->
               Instance.cast_objective_ability(zone, player, %{
                 spell4_id: @throw,
                 target_id: slank.entity.guid,
                 client_cast_id: System.unique_integer([:positive])
               })

               Process.sleep(500)
               count(zone, @captures) > 0
             end,
             10_000
           ),
           "a slank that came back does not count: #{inspect(objective(zone, @captures))}"

    assert script_errors(zone) == []
  end

  test "one shopper finishes the Basement with a plushie missing: a taken plushie counts again after its time" do
    # (a taken unit counts for the same shopper again after five minutes: three seconds here)
    previous = TimeScale.factor()
    TimeScale.put_factor!(100)
    on_exit(fn -> TimeScale.put_factor!(previous) end)

    zone = zone(@basement)
    player = shopper(zone)
    open(zone, player, @basement, @basement_marker)
    await_status(zone, @plushies, :active)

    [gone | rest] = alive(zone, [@plushie])
    assert length(rest) == 39
    damage(zone, gone.entity.guid, player, 100_000_000)
    assert eventually(fn -> length(alive(zone, [@plushie])) == 39 end, 3_000)

    take = fn unit ->
      move(zone, player, unit.entity.position)
      Instance.activate_unit(zone, player, unit.entity.guid, :plain)
    end

    Enum.each(rest, take)
    assert eventually(fn -> count(zone, @plushies) == 39 end, 5_000)
    assert status(zone, @plushies) == :active

    assert eventually(
             fn ->
               take.(hd(rest))
               Process.sleep(200)
               status(zone, @plushies) == :succeeded
             end,
             10_000
           ),
           "thirty-nine plushies do not finish the store: #{inspect(objective(zone, @plushies))}"
  end
end
