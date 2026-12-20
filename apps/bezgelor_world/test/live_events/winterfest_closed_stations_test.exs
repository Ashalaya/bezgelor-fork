defmodule BezgelorWorld.LiveEvents.WinterfestClosedStationsTest do
  @moduledoc """
  The SuperMall's closed stations: every station of the definition's `run.stations` that is not in
  `run.finished` is closed, and a closed station is inert (public event 679, world 3094).

  The closed stations are read from the definition, not named here. The test then checks, for a
  real zone and for the draw:

    * the draw never picks a closed station: over 500 seeds, after a loss (`draw_again`) and for a
      player who joins a running run late;
    * walking into a closed station's area finds none of its units standing there, and changes
      nothing in the event (no objective of it opens, no station line is sent);
    * the medal thresholds of a run are reachable with the finished stations and the Main Event.

  The units of a closed station are found from the definition as its objectives' credit and
  abilities (with the objectives they open beside and succeed with), and placed from the instance
  document. The walk visits each place the document puts one of them.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @entry 47_085
  @seeds 500

  defp definition, do: Definitions.get(@event)

  # -- the closed stations, read from the definition ----------------------------------------

  # The station groups of the pool that the definition does not finish.
  defp closed_groups(definition) do
    finished = definition.run.finished

    for group <- definition.run.stations,
        Run.station_id(definition, group) not in finished,
        do: group
  end

  defp steps_of(groups), do: groups |> Enum.flat_map(&List.flatten/1) |> Enum.uniq()

  # A group's objectives with those they open beside and succeed with.
  defp objectives_of(definition, group) do
    own = List.flatten(group)

    own ++
      Enum.flat_map(own, fn o ->
        Map.get(definition.alongside || %{}, o, []) ++
          Map.get(definition.succeed_with || %{}, o, [])
      end)
  end

  # The Creature2 ids a group's objectives use: what they credit (activate, kill) and what their
  # abilities are cast at.
  defp creatures_of_group(definition, group) do
    for o <- objectives_of(definition, group),
        c <- credit_creatures(definition, o) ++ ability_creatures(definition, o),
        uniq: true,
        do: c
  end

  defp credit_creatures(definition, o) do
    credit = Map.get(definition.credit || %{}, o, %{})
    Map.get(credit, :activate, []) ++ Map.get(credit, :kill, [])
  end

  defp ability_creatures(definition, o),
    do: Map.get(Map.get(definition.abilities || %{}, o, %{}), :creatures, [])

  # -- the draw -----------------------------------------------------------------------------

  test "the definition has closed stations to test (the draw pool is the finished ones)" do
    closed = closed_groups(definition())

    assert closed != [],
           "every station is finished: this test has nothing closed to check (finished #{inspect(definition().run.finished)})"
  end

  test "a run never draws a closed station: over #{@seeds} seeds, after a loss, and for a late joiner" do
    definition = definition()
    closed = steps_of(closed_groups(definition))
    assert closed != []

    for seed <- 1..@seeds do
      drawn = Run.draw(definition, seed)

      assert Enum.filter(List.flatten(drawn.sequence), &(&1 in closed)) == [],
             "seed #{seed} plays closed steps #{inspect(Enum.filter(List.flatten(drawn.sequence), &(&1 in closed)))}"

      # The run after this one, after a loss or a win: the redraw draws from the same pool.
      for plays <- 1..3 do
        again = Run.draw_again(definition, drawn, plays)

        assert Enum.filter(List.flatten(again.sequence), &(&1 in closed)) == [],
               "seed #{seed}, redraw #{plays}, plays closed steps"
      end
    end

    # A player who joins a run already started: the run's sequence is the drawn one, closed steps
    # not in it.
    for seed <- Enum.take_random(1..@seeds, 20) do
      drawn = Run.draw(definition, seed)
      {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

      late = %{
        guid: 0x2000_0100 + seed,
        character_id: 9_100 + seed,
        name: "Late",
        class: 1,
        path: 0,
        level: 20
      }

      {e, _} = PublicEvent.join(e, late, 1)

      assert Enum.filter(List.flatten(e.definition.sequence), &(&1 in closed)) == [],
             "seed #{seed}: a late joiner's run plays closed steps"
    end
  end

  # -- the zone -----------------------------------------------------------------------------

  describe "walking into a closed station's area" do
    setup do
      Stations.check!()
      :ok
    end

    test "finds none of its units standing there and changes nothing in the event" do
      definition = definition()
      closed = closed_groups(definition)

      closed_creatures =
        closed |> Enum.flat_map(&creatures_of_group(definition, &1)) |> Enum.uniq()

      assert closed_creatures != [],
             "the closed stations name no creature: nothing to check"

      assert placed_count(definition, closed) > 0,
             "the instance places none of the closed stations' creatures: nothing to walk to"

      zone =
        start_zone(
          world_id: @mall,
          instance_id: 4_303,
          scripts: Stations.zone_scripts(),
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      player =
        enter(zone, connection(), id: 975_900_001, position: wl(@entry), character: [level: 20])

      assert eventually(fn -> running(zone) != nil end, 8_000) ||
               flunk("the arrival did not start event #{@event}")

      before = states(zone)

      # The places the instance document puts each closed creature, station by station.
      placed =
        for group <- closed,
            spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
            spawn.creature_id in creatures_of_group(definition, group),
            do: {Run.station_id(definition, group), spawn}

      for {station, spawn} <- placed do
        {x, y, z} = spawn.position
        move(zone, player, {x, y, z})

        standing =
          for c <- creatures_of_group(definition, closed_group(closed, station)),
              unit <- creatures_of(zone, c, {x, y, z}, 3.0),
              unit.ai.state != :dead,
              do: {c, unit.entity.guid}

        assert standing == [],
               "closed station #{station}: #{inspect(standing)} stands at #{inspect({x, y, z})} " <>
                 "(spawn #{spawn.id}), so a player can use it"
      end

      assert states(zone) == before,
             "walking through the closed stations changed the event: #{inspect(states(zone) -- before)}"

      for group <- closed, o <- objectives_of(definition, group) do
        status = (objective(zone, o) || %{})[:status]

        assert status in [nil, :inactive],
               "closed objective #{o} (station #{Run.station_id(definition, group)}) is #{inspect(status)}"
      end
    end
  end

  describe "walking into each closed station's area, unit by unit" do
    setup do
      Stations.check!()
      :ok
    end

    test "finds none of its interactive units standing, for every closed station" do
      definition = definition()
      finished = definition.run.finished
      interactive = definition.run.units.interactive
      areas = definition.run.areas

      # Each closed station: its areas (the client's WorldLocation2 rows), and the instance's units of
      # the interactive kinds inside them, read from the document, not from the code under test.
      closed =
        for {station, locations} <- areas, station not in finished do
          circles =
            for id <- locations,
                {:ok, w} <- [BezgelorData.get_world_location(id)],
                do: {w.position0 / 1, w.position2 / 1, w.radius / 1}

          units =
            for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
                spawn.creature_id in interactive,
                {x, _y, z} = spawn.position,
                Enum.any?(circles, fn {cx, cz, r} ->
                  :math.sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz)) <= r
                end),
                do: spawn

          {station, units}
        end

      assert Enum.sum(for {_, units} <- closed, do: length(units)) > 0,
             "no interactive unit of a closed station is placed in its area: nothing to walk to"

      zone =
        start_zone(
          world_id: @mall,
          instance_id: 4_304,
          scripts: Stations.zone_scripts(),
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      player =
        enter(zone, connection(), id: 975_900_002, position: wl(@entry), character: [level: 20])

      assert eventually(fn -> running(zone) != nil end, 8_000) ||
               flunk("the arrival did not start event #{@event}")

      for {station, units} <- closed, spawn <- units do
        {x, y, z} = spawn.position
        move(zone, player, {x, y, z})

        standing =
          for unit <- creatures_of(zone, spawn.creature_id, {x, y, z}, 3.0),
              unit.ai.state != :dead,
              do: unit.entity.guid

        assert standing == [],
               "closed station #{station}: creature #{spawn.creature_id} (#{spawn.id}) stands at " <>
                 "#{inspect({x, y, z})}, so a player can use it"
      end
    end
  end

  defp placed_count(definition, closed) do
    creatures = closed |> Enum.flat_map(&creatures_of_group(definition, &1))

    Enum.count(
      Instances.spawns(Instances.for_world(@mall), :normal),
      &(&1.creature_id in creatures)
    )
  end

  defp closed_group(closed, station),
    do: Enum.find(closed, &(Run.station_id(definition(), &1) == station))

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

  # The event's objectives as the zone sees them, to compare before and after the walk.
  defp states(zone) do
    case running(zone) do
      nil -> :none
      e -> e.objective_states |> Enum.map(&{&1.id, &1.status}) |> Enum.sort()
    end
  end

  # -- the medal ------------------------------------------------------------------------------

  test "the medal thresholds are reachable with the finished stations and the Main Event" do
    definition = definition()
    drawn = Run.draw(definition, 1)
    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
    [bronze, silver, gold] = PublicEvent.run_thresholds(e)

    main = get_in(definition, [:run, :main_event_objective])

    closed =
      closed_groups(definition)
      |> steps_of()
      |> Enum.flat_map(&[&1 | Map.get(definition.alongside || %{}, &1, [])])

    offers = definition.offers || %{}

    # What the run offers: its steps, the objectives they open beside, its bonuses and what those offer
    # (the set PublicEvent.run_thresholds sums), without the Main Event's own points.
    steps = drawn.sequence |> List.flatten() |> Enum.uniq()
    beside = Enum.flat_map(steps, &Map.get(definition.alongside || %{}, &1, []))
    ids = Enum.uniq(steps ++ beside)

    ids =
      Enum.uniq(ids ++ Enum.flat_map(ids, &Map.get(offers, &1, [])) ++ (definition.bonus || []))

    offered = Enum.reject(ids, &(&1 == main))

    points = fn id ->
      case e.objectives[id] do
        %{def: %{medal_points: n}} when is_integer(n) -> n
        _ -> 0
      end
    end

    may_fail = definition.may_fail || []
    total = points.(main) + Enum.sum(Enum.map(offered, points))
    reachable = points.(main) + Enum.sum(for id <- offered, id not in may_fail, do: points.(id))
    may = Enum.sum(for id <- offered, id in may_fail, do: points.(id))

    IO.puts(
      "[closed-stations] finished #{inspect(definition.run.finished)}; drawn #{length(drawn.stations)} stations; " <>
        "main #{main} = #{points.(main)}; offered #{length(offered)} objectives = #{total - points.(main)} points " <>
        "(may fail #{may}); thresholds bronze #{bronze} silver #{silver} gold #{gold}; reachable #{reachable}"
    )

    assert Enum.reject(offered, &(&1 in closed)) == offered,
           "the run offers closed objectives: #{inspect(Enum.filter(offered, &(&1 in closed)))}"

    # Gold is every point the open stations offer (the thresholds sum what the drawn run offers, so
    # nothing of a closed station counts); bronze must not need the optional or timed points.
    assert gold <= total,
           "gold #{gold} counts #{gold - total} points the open stations do not offer"

    assert bronze <= reachable,
           "bronze #{bronze} needs timed or optional points (reachable without them: #{reachable})"
  end
end
