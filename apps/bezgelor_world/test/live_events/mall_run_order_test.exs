defmodule BezgelorWorld.LiveEvents.MallRunOrderTest do
  @moduledoc """
  The SuperMall's run order: retail ran five different random mini-events (the mall's stations) and
  then the Main Event. The 679 definition's `run` section says which steps are the stations
  (`stations`, the whole pool), which of them are finished and may be drawn (`finished`, each by its
  id: its first step), how many a run draws (`draw`), which steps always come first and last
  (`opening`, `main_event`), and that a second entry draws a different set (`redraw`).

  A run draws only from the finished stations, as many as are finished up to `draw`, so a station
  that is not done is never drawn and cannot stop a run. A run is reproducible from its seed, never
  repeats a station, always ends in the Main Event, and comes out differently the next time. The
  `sequence` the game plays is the opening, then the steps of the drawn stations in the drawn order,
  each step a step of its own (a station's gather, then what it opens), then the Main Event.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)

  # The whole pool finished: what the run draws from once every station is done (five of the seven).
  defp all_finished do
    run = definition().run

    put_in(
      definition(),
      [:run],
      Map.put(run, :finished, Enum.map(run.stations, &List.first(List.flatten(&1))))
    )
  end

  # The station groups a drawn run picked, by their id (`Run.station_id/2`).
  defp picked(drawn) do
    for group <- drawn.stations, do: group |> Enum.flat_map(& &1) |> List.first()
  end

  test "the run section names the pool, the finished stations, how many are drawn, and what frames them" do
    run = definition().run

    assert run.draw == 5
    assert is_list(run.stations) and length(run.stations) >= run.draw
    assert run.opening != []
    assert run.main_event != []
    assert run.redraw == true

    # Every station is a list of steps, and no two share a step.
    for group <- run.stations, do: assert(is_list(group) and group != [])

    steps = Enum.flat_map(run.stations, &List.flatten/1)
    assert steps == Enum.uniq(steps), "a step belongs to two stations"

    # Every finished station is one of the pool's, named by its first step.
    ids = Enum.map(run.stations, &Run.station_id(definition(), &1))
    assert run.finished != [] and run.finished -- ids == []

    # The Main Event is not one of the stations.
    main = List.flatten(run.main_event)

    for group <- run.stations, do: assert(group -- main == group)
  end

  test "a run draws only finished stations: as many as are finished (up to the draw), then the Main Event" do
    drawn = Run.draw(definition(), 424_242)
    finished = definition().run.finished
    expected = min(definition().run.draw, length(finished))

    assert length(drawn.stations) == expected
    assert picked(drawn) -- finished == [], "a station that is not finished was drawn"
    assert picked(drawn) == Enum.uniq(picked(drawn)), "a station was drawn twice"

    # Every finished station is drawn while there are no more of them than a run draws.
    if length(finished) <= definition().run.draw,
      do: assert(Enum.sort(picked(drawn)) == Enum.sort(finished))

    run = definition().run
    sequence = drawn.sequence
    opening = Enum.map(run.opening, &List.flatten/1)
    main_event = Enum.map(run.main_event, &List.flatten/1)

    assert Enum.take(sequence, length(opening)) == opening
    assert Enum.take(sequence, -length(main_event)) == main_event

    # The middle is the drawn stations' steps, each step a step of its own, in the drawn order.
    steps = Enum.flat_map(drawn.stations, fn group -> Enum.map(group, &List.flatten/1) end)
    assert Enum.slice(sequence, length(opening), length(steps)) == steps
    assert length(steps) > length(drawn.stations), "a station's steps were run into one"
  end

  test "an unfinished station is never drawn, leaves no step in the sequence, and the run still ends in the Main Event" do
    # The definition as it is, and the same with its last finished station taken off the list (so
    # there is an unfinished station to look for however many are finished).
    real = definition()
    fewer = put_in(real, [:run, :finished], Enum.drop(real.run.finished, -1))

    for definition <- [real, fewer] do
      unfinished =
        Enum.map(definition.run.stations, &List.first(List.flatten(&1))) --
          definition.run.finished

      if definition == fewer, do: assert(unfinished != [])

      for seed <- 1..200 do
        drawn = Run.draw(definition, seed)
        assert Enum.all?(unfinished, &(&1 not in picked(drawn)))

        steps = List.flatten(drawn.sequence)

        for id <- unfinished,
            do: refute(id in steps, "step #{id} of an unfinished station is in the run")

        assert List.last(drawn.sequence) ==
                 definition.run.main_event |> Enum.map(&List.flatten/1) |> List.last()
      end
    end
  end

  test "a run with nothing finished is the opening and the Main Event" do
    run = definition().run
    drawn = definition() |> put_in([:run], Map.put(run, :finished, [])) |> Run.draw(1)

    assert drawn.stations == []

    assert drawn.sequence ==
             Enum.map(run.opening, &List.flatten/1) ++ Enum.map(run.main_event, &List.flatten/1)
  end

  test "five different stations are drawn once every station is finished" do
    drawn = Run.draw(all_finished(), 424_242)

    assert length(drawn.stations) == 5
    assert picked(drawn) == Enum.uniq(picked(drawn))
  end

  test "the same seed draws the same run, and two seeds usually draw different ones" do
    assert Run.draw(all_finished(), 77).sequence == Run.draw(all_finished(), 77).sequence

    different = for seed <- 1..20, uniq: true, do: picked(Run.draw(all_finished(), seed))
    assert length(different) > 1
  end

  test "every finished station can come up" do
    pool = Enum.map(all_finished().run.stations, &Run.station_id(definition(), &1))

    seen =
      for seed <- 1..400, reduce: MapSet.new() do
        acc -> Enum.reduce(picked(Run.draw(all_finished(), seed)), acc, &MapSet.put(&2, &1))
      end

    never = Enum.reject(pool, &MapSet.member?(seen, &1))
    assert never == [], "stations never drawn: #{inspect(never)}"
  end

  test "a second entry draws a different set" do
    first = Run.draw(all_finished(), 11)
    second = Run.draw_again(all_finished(), first)

    assert second.seed != first.seed
    assert length(second.stations) == 5
    refute second.stations == first.stations
  end

  test "a station finishing adds one number to the data and nothing else" do
    real = definition()
    run = real.run

    # The station that joins: one the pool holds that is not finished yet or, once every station
    # is finished, the last finished one, taken off the list first.
    id =
      Enum.find_value(run.stations, fn group ->
        id = Run.station_id(real, group)
        if id not in run.finished, do: id
      end) || List.last(run.finished)

    base = put_in(real, [:run, :finished], run.finished -- [id])
    grown = put_in(base, [:run, :finished], base.run.finished ++ [id])
    expected = min(run.draw, length(base.run.finished) + 1)

    drawn = for seed <- 1..50, do: Run.draw(grown, seed)

    for d <- drawn, do: assert(length(d.stations) == expected)
    assert Enum.any?(drawn, &(id in picked(&1))), "the new station never came up"

    if length(grown.run.finished) <= run.draw,
      do: for(d <- drawn, do: assert(id in picked(d)))

    for d <- for(seed <- 1..50, do: Run.draw(base, seed)), do: refute(id in picked(d))
  end
end
