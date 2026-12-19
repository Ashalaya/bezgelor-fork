defmodule BezgelorWorld.LiveEvents.MallRunOrderTest do
  @moduledoc """
  The SuperMall's run order: retail ran five different random mini-events (the mall's stations) and
  then the Main Event, where the client tables alone give a fixed order of sixteen steps. The 679
  definition's `run` section says which steps are the stations (`stations`), how many of them a run
  draws (`draw`), which steps always come first and last (`opening`, `main_event`), and that a second
  entry draws a different set (`redraw`).

  A run is reproducible from its seed, never repeats a station, always ends in the Main Event, and
  comes out differently the next time. The `sequence` the game plays is the station list drawn, in the
  drawn order, with the opening and the Main Event around it.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)

  # The station groups the 679 entry lists, by the id each is known by (`Run.station_id/2`).
  defp stations, do: Enum.map(definition().run.stations, &Run.station_id(definition(), &1))

  # The station groups a drawn run picked, by their id (`Run.station_id/2`).
  defp picked(drawn) do
    for group <- drawn.stations, do: group |> Enum.flat_map(& &1) |> List.first()
  end

  test "the run section names the stations, how many are drawn, and what frames them" do
    run = definition().run

    assert run.draw == 5
    assert is_list(run.stations) and length(run.stations) >= run.draw
    assert run.opening != []
    assert run.main_event != []
    assert run.redraw == true

    # Every station is a list of steps of the sequence, and no two share a step.
    for group <- run.stations, do: assert(is_list(group) and group != [])

    steps = Enum.flat_map(run.stations, &List.flatten/1)
    assert steps == Enum.uniq(steps), "a step belongs to two stations"

    # Every step of the station groups is in the sequence.
    sequence = List.flatten(definition().sequence)
    for id <- steps, do: assert(id in sequence, "step #{id} is not in the sequence")

    # The Main Event is not one of the stations.
    main = List.flatten(run.main_event)

    for group <- run.stations, do: assert(group -- main == group)
  end

  test "a run draws five different stations and ends in the Main Event" do
    drawn = Run.draw(definition(), 424_242)

    assert length(drawn.stations) == 5
    assert picked(drawn) == Enum.uniq(picked(drawn))

    # The sequence: the opening, the five stations in the drawn order, then the Main Event.
    run = definition().run
    sequence = drawn.sequence

    opening = Enum.map(run.opening, &List.flatten/1)
    main_event = Enum.map(run.main_event, &List.flatten/1)
    steps = Enum.map(drawn.stations, &List.flatten/1)

    assert Enum.take(sequence, length(opening)) == opening
    assert Enum.take(sequence, -length(main_event)) == main_event
    assert List.last(sequence) == List.last(main_event)

    # The middle is the five stations, in the drawn order and nothing else.
    middle = Enum.slice(sequence, length(opening), length(steps))
    assert middle == steps
  end

  test "the same seed draws the same run, and two seeds usually draw different ones" do
    assert Run.draw(definition(), 77).sequence == Run.draw(definition(), 77).sequence

    different =
      for seed <- 1..20, uniq: true do
        pick = picked(Run.draw(definition(), seed))
        pick
      end

    assert length(different) > 1
  end

  test "every station of the pool can come up" do
    pool = stations()

    seen =
      for seed <- 1..400, reduce: MapSet.new() do
        acc -> Enum.reduce(picked(Run.draw(definition(), seed)), acc, &MapSet.put(&2, &1))
      end

    never = Enum.reject(pool, &MapSet.member?(seen, &1))
    assert never == [], "stations never drawn: #{inspect(never)}"
  end

  test "a second entry draws a different set" do
    first = Run.draw(definition(), 11)
    second = Run.draw_again(definition(), first)

    assert second.seed != first.seed
    assert length(second.stations) == 5
    refute second.stations == first.stations
  end

  test "a pool no larger than a draw still fills the run without repeating a station" do
    run = definition().run

    small =
      definition()
      |> put_in([:run], %{run | stations: Enum.take(run.stations, 3), draw: 3})
      |> Run.draw(9)

    assert length(small.stations) == 3
    assert picked(small) == Enum.uniq(picked(small))
  end
end
