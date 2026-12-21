defmodule BezgelorWorld.LiveEvents.MallRunGmAdvanceTest do
  @moduledoc """
  A game master moves every step of a SuperMall run on by hand: `/c event advance 679 <objective> 100`, the same
  number for every step. Two shoppers are in the run and neither plays anything. After each command the step is
  done, both shoppers are told so, and the next step opens; each station counts as won, and the run ends and
  pays like one that was played.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) and AutoMania (4526) are not in the run unless a test plays them as finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609, 4526])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent.Commands
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.Winterfest
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 240_000

  @mall 3094
  @event 679
  @cold_cash 9
  @entry 47_085
  @succeeded 2

  # Every step a run of the five stations waits for: the greeter's, each station's, the Main Event's.
  @stations %{
    4609 => [4609, 4485],
    4567 => [4567, 4566],
    4526 => [4526, 4568, 5102],
    4603 => [4603, 4601],
    4537 => [4537, 4502, 4503, 4504, 4505]
  }
  @main_event [4578, 5060, 5061, 5062]

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_306,
      public_events: [Stations.with_finished(Stations.definition(), Map.keys(@stations))],
      scripts:
        Stations.zone_scripts([
          {:map, [@mall], Winterfest.Gathers, nil},
          {:map, [@mall], Winterfest.BargainBasement, nil}
        ]),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp shopper(zone) do
    id = 977_300_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])}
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

  # The stations the run has won (`MallRunStations.won_stations/1`), as a set.
  defp wins({world_id, instance_id}) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()
    MapSet.new(BezgelorWorld.MallRunStations.won_stations(state.public_events.events[@event]))
  end

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # How many of the packets tell a shopper that `id` has succeeded.
  defp told(packets, id) do
    Enum.count(packets, fn
      {:server_public_event_objective_status_update, data} ->
        {:ok, objective, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, status, _} = PacketReader.read_bits(r, 32)
        {objective, status} == {id, @succeeded}

      _ ->
        false
    end)
  end

  defp advance(zone, gm, id) do
    assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 8_000),
           "step #{id} did not open: #{inspect(objective(zone, id))}"

    # A gather has its headcount from the zone's next tick on; before it the command moves nothing.
    assert eventually(fn -> objective(zone, id).required > 0 end, 3_000)
    _ = collect_packets(50)

    said = Commands.event(["advance", "#{@event}", "#{id}", "100"], zone, gm)
    assert said == "Advanced #{@event} objective #{id} by 100."
  end

  test "every step of every station is moved on by a game master's advance of 100" do
    zone = zone()
    {id, gm} = shopper(zone)
    {id_b, _other} = shopper(zone)

    moved = fn step ->
      advance(zone, gm, step)

      assert eventually(fn -> status(zone, step) == :succeeded end, 3_000),
             "the advance left step #{step} at #{inspect(objective(zone, step))}"

      assert told(collect_packets(200), step) == 2, "the two shoppers were not told of #{step}"
    end

    moved.(4388)
    drawn = Stations.drawn_in_zone(zone)
    assert Enum.sort(drawn) == Enum.sort(Map.keys(@stations))

    for {station, n} <- Enum.with_index(drawn, 1) do
      Enum.each(@stations[station], moved)

      won = MapSet.new(Enum.take(drawn, n))
      assert wins(zone) == won, "station #{station} is not won"
    end

    {last, before} = List.pop_at(@main_event, -1)
    Enum.each(before, moved)
    advance(zone, gm, last)
    assert eventually(fn -> running(zone) == nil end, 8_000), "the run did not end"

    %{medals: medals} =
      zone |> activity(:public_events) |> Map.get(:finished) |> Enum.find(&(&1.id == @event))

    tier = Map.fetch!(medals, id)
    pay = Stations.pay(Stations.definition(), Enum.at([:bronze, :silver, :gold], tier - 1))

    for who <- [id, id_b] do
      assert eventually(fn -> cold_cash(who) == pay end, 5_000),
             "shopper #{who} was paid #{cold_cash(who)}, not #{pay}"
    end

    assert script_errors(zone) == []
  end
end
