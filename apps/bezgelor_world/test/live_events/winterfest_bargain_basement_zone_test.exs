defmodule BezgelorWorld.LiveEvents.WinterfestBargainBasementZoneTest do
  @moduledoc """
  The Bargain Basement played in a real zone past its four minutes (4608): the count (4485) stays open
  until forty plushies are gathered, the station is then won and paid like one done in time, and only the
  clock's own medal points are missing. In the recordings of the SuperMall a group gathered on for about
  5:20 and the run went on.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) is closed in the run unless it is among the stations the run finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @mall 3094
  @event 679
  @cold_cash 9
  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197
  @gather 4609
  @gather_marker 49_199
  @plushies 4485
  @plushie 68_341
  @clock 4608
  @showroom_gather 4578
  @main 4577

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_609,
      public_events: [Stations.with_finished(Stations.definition(), [@gather])],
      scripts:
        Stations.zone_scripts([
          {:public_event, [@event], BezgelorWorld.Scripts.Winterfest.BargainBasement, nil}
        ]),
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
      nil -> %{status: nil, count: nil}
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: objective(zone, id).status

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk("objective #{id} is #{inspect(objective(zone, id))}, not #{status}")
  end

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  defp succeed(zone, step) do
    await_status(zone, step, :active)
    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, step}])
  end

  defp plushies(zone), do: creatures_of(zone, @plushie, {0.0, 0.0, 0.0}, 100_000.0)

  # Takes the plushies `guids` one after the other, each where it stands by then: they hop.
  defp collect(zone, player, guids) do
    for guid <- guids do
      taken = objective(zone, @plushies).count
      unit = Enum.find(plushies(zone), &(&1.entity.guid == guid))
      move(zone, player, unit.entity.position)
      Instance.activate_unit(zone, player, guid, :plain)

      assert eventually(fn -> objective(zone, @plushies).count == taken + 1 end, 3_000),
             "plushie #{taken + 1} did not count: #{inspect(objective(zone, @plushies))}"
    end
  end

  # The stations each character has won in the running run.
  defp wins({world_id, instance_id}) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()
    state.public_events.events[@event].run_wins
  end

  # The four minutes are over: their start is set back by that much.
  defp run_out_the_clock({world_id, instance_id}) do
    path = [
      Access.key!(:public_events),
      Access.key!(:events),
      @event,
      Access.key!(:objectives),
      @clock
    ]

    Instance.via_tuple(world_id, instance_id)
    |> GenServer.whereis()
    |> :sys.replace_state(fn state ->
      update_in(state, path, &%{&1 | activated_at: &1.activated_at - 240_000})
    end)
  end

  test "the four minutes run out: the plushies go on to forty, and it is a station won and paid as one" do
    zone = zone()
    id = 976_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])

    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @gather, :active)
    move(zone, player, wl(@gather_marker))
    await_status(zone, @plushies, :active)

    guids = for unit <- plushies(zone), do: unit.entity.guid
    assert length(guids) == 40
    {first, rest} = Enum.split(guids, 10)
    collect(zone, player, first)

    run_out_the_clock(zone)
    await_status(zone, @clock, :failed, 3_000)

    # The clock ends nothing, and a group that stands still is given nothing: the store's count stands
    # where it was, no station is won, and the next step stays closed.
    refute eventually(fn -> status(zone, @plushies) != :active end, 2_500),
           "the four minutes closed the store: #{inspect(objective(zone, @plushies))}"

    assert objective(zone, @plushies).count == 10
    assert status(zone, @showroom_gather) == :inactive
    assert wins(zone) == %{}, "a store nobody emptied is won: #{inspect(wins(zone))}"

    collect(zone, player, rest)
    await_status(zone, @plushies, :succeeded)
    assert objective(zone, @plushies).count == 40
    assert status(zone, @clock) == :failed, "the missed time limit was made good"
    assert wins(zone) == %{id => MapSet.new([@gather])}

    succeed(zone, @showroom_gather)
    succeed(zone, @main)
    assert eventually(fn -> running(zone) == nil end, 5_000) || flunk("the run did not end")

    won = Stations.pay(Stations.definition(), 1)

    assert eventually(fn -> cold_cash(id) == won end, 3_000) ||
             flunk("a late Basement was paid #{cold_cash(id)}, not the #{won} of a station won")

    assert script_errors(zone) == []
  end
end
