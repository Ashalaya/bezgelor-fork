defmodule BezgelorWorld.LiveEvents.WinterfestBargainBasementTest do
  @moduledoc """
  The Bargain Basement station of Protostar Winterfest's SuperMall (public event 679): the mall's
  units it counts and its own lines in the 679 definition, then what the engine does with them.

  Retail: "Everyone gather in front of the Bargain Basement store" (4609, a gather objective at
  WorldLocation2 49199), then "Gather the Protostar Limited-Edition Golden Plushies!" (4485, 40 of
  them, credited by collecting them) with "Find and retrieve the rare gold Protostar Bobbleheads"
  (4572, 5, optional) beside it and "Get all the Golden Plushies in the time limit!" (4608, four
  minutes, the station's gate, met with the count). The step order belongs to the 679 definition
  (`public_event_definitions.json`); these tests drive the station's own two steps.

  The units are the client's: Creature2 68341 "Golden Plushie" and 68415 "Golden Protostar
  Bobblehead", both of which the mall places (the second is a collectable unit, CreationTypeEnum 8).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @mall 3094
  @event 679
  @gather 4609
  @plushies 4485
  @bobbleheads 4572
  @timer 4608
  @main 4577

  @plushie 68_341
  @bobblehead 68_415

  @player %{guid: 0x2000_0001, character_id: 1, name: "Shopper", class: 1, path: 0, level: 20}

  # The definition as the server reads it: the station's lines from the data file, with the step
  # order the run plays (the order is the 679 definition's, driven by the run's own file).
  defp definition do
    Definitions.get(@event)
    |> Map.put(:sequence, [[@gather], [@plushies]])
    |> Map.put(:start, %{kind: :script})
  end

  defp started do
    {e, _out} = PublicEvent.new(Data.template(@event), definition(), 0)
    {e, _} = PublicEvent.join(e, @player, 0)
    e
  end

  # The group stands in front of the store: the gather objective succeeds and the station opens.
  defp at_the_station do
    {e, _out} = PublicEvent.tick(started(), 1_000, %{@gather => 1})
    e
  end

  defp gather(e, creature, n) do
    Enum.reduce(1..n, {e, []}, fn _, {e, out} ->
      {e, more} = PublicEvent.credit(e, @player.guid, {:activate, creature, []}, 2_000)
      {e, out ++ more}
    end)
  end

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  # -- the mall's data -----------------------------------------------------------------------

  test "the mall places the forty plushies and the five bobbleheads the station counts" do
    placed =
      Instances.spawns(Instances.for_world(@mall), :normal)
      |> Enum.frequencies_by(& &1.creature_id)

    assert placed[@plushie] == 40, "the mall places #{placed[@plushie] || 0} golden plushies"

    assert placed[@bobblehead] == 5,
           "the mall places #{placed[@bobblehead] || 0} golden bobbleheads"

    # The bobbleheads are collectable units (the client's Collect activation), and the plushies are
    # plain units a shopper presses: that is how each is gathered.
    spawns = Instances.spawns(Instances.for_world(@mall), :normal)
    assert Enum.all?(spawns, &(&1.creature_id != @bobblehead or &1.entity_type == 8))
    assert Enum.all?(spawns, &(&1.creature_id != @plushie or &1.entity_type == 0))
  end

  test "the units the station counts are the ones the mall stands in the store" do
    in_store =
      for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
          spawn.creature_id in [@plushie, @bobblehead],
          do: spawn

    # The store's area is WorldLocation2 51215 (62 m round 344.122 -907.238 272.641): every unit
    # stands inside it, so a shopper gathering them stays in the station's store.
    assert length(in_store) == 45

    for %{id: id, position: {x, _, z}} <- in_store do
      assert :math.sqrt((x - 344.122) ** 2 + (z - 272.641) ** 2) <= 62.0,
             "#{id} stands outside the Bargain Basement (WorldLocation2 51215)"
    end
  end

  test "the data gives the station its credit, its four-minute gate and its optional bobbleheads" do
    d = Definitions.get(@event)

    assert %{activate: [@plushie]} = d.credit[@plushies]
    assert %{activate: [@bobblehead]} = d.credit[@bobbleheads]

    # The four-minute goal opens beside the count and is met with it. The bobbleheads open beside it
    # too but are not met with it: each one is worth 100 medal points, which a player who finds none
    # must not be given (corrected: they used to close with the station, scoring 100 for nothing).
    assert @timer in d.alongside[@plushies]
    assert @bobbleheads in d.alongside[@plushies]
    assert @timer in d.succeed_with[@plushies]
    refute @bobbleheads in d.succeed_with[@plushies]
    assert @bobbleheads in d.not_required
    # A station's gate may run out without failing the run, and it is not a step of the run.
    assert @timer in d.may_fail
    assert @timer in d.not_required
  end

  test "the station's script is bound to the event" do
    assert {BezgelorWorld.Scripts.Winterfest.BargainBasement, nil} in BezgelorWorld.Script.Registry.lookup(
             :public_event,
             @event
           )
  end

  # -- the station at the engine -------------------------------------------------------------

  test "the gather in front of the store opens the station: the count beside the four-minute goal" do
    e = at_the_station()

    assert e.objectives[@gather].status == :succeeded
    assert e.objectives[@plushies].status == :active
    assert PublicEvent.required(e.objectives[@plushies]) == 40

    # The bobbleheads are optional and open with the count.
    assert e.objectives[@bobbleheads].status == :active
    assert e.objectives[@bobbleheads].def.category == :optional
    assert PublicEvent.required(e.objectives[@bobbleheads]) == 5

    # The gate opens with it and is not one of the steps the run waits for.
    assert e.objectives[@timer].status == :active
    assert e.objectives[@timer].def.failure_ms == 240_000
    assert e.status == :active
  end

  test "collecting a Golden Plushie counts one plushie, forty of them are the station" do
    e = at_the_station()
    assert PublicEvent.crediting(e, {:activate, @plushie, []}) == [@plushies]
    # A bobblehead is the other objective's, not the count's.
    assert PublicEvent.crediting(e, {:activate, @bobblehead, []}) == [@bobbleheads]

    {e, _} = gather(e, @plushie, 1)
    assert e.objectives[@plushies].count == 1
    assert e.objectives[@plushies].status == :active

    {e, out} = gather(e, @plushie, 39)
    assert e.objectives[@plushies].status == :succeeded
    assert e.objectives[@plushies].count == 40

    # In time: the four-minute goal succeeds with the count rather than running out.
    assert e.objectives[@timer].status == :succeeded
    assert Enum.any?(transitions(out), &match?({:objective, @timer, :succeeded, _}, &1))
    # A member's contribution is counted.
    assert PublicEvent.contribution(e, @player.character_id) > 0
  end

  test "the five bobbleheads are optional: the station is done without them and they add nothing" do
    e = at_the_station()

    {e, _} = gather(e, @plushie, 40)
    assert e.objectives[@plushies].status == :succeeded
    assert e.objectives[@timer].status == :succeeded

    # They stay open, optional and uncounted (corrected: closing with the station gave their 100 medal
    # points to a run that found none).
    assert e.objectives[@bobbleheads].status == :active
    assert e.objectives[@bobbleheads].count == 0
    # Forty plushies at the count's own credit each: the bobbleheads' medal points never counted.
    assert PublicEvent.contribution(e, @player.character_id) == 400
  end

  test "out of time: the four-minute goal fails and the count goes on to its forty" do
    e = at_the_station()
    activated_at = e.objectives[@timer].activated_at
    assert is_integer(activated_at)

    {e, out} = PublicEvent.tick(e, activated_at + 240_001, %{@gather => 1})
    assert e.objectives[@timer].status == :failed
    assert Enum.any?(transitions(out), &match?({:objective, @timer, :failed, _}, &1))

    # A goal that may fail does not fail the event, and it closes nothing: the plushies still count.
    assert e.status == :active
    assert e.objectives[@plushies].status == :active

    {e, _} = gather(e, @plushie, 39)
    assert e.objectives[@plushies].status == :active
    {e, _} = gather(e, @plushie, 1)
    assert e.objectives[@plushies].status == :succeeded
    assert e.objectives[@timer].status == :failed, "the missed time limit was made good"
  end

  # The run's event up to the Main Event, with the Basement its only station: the gather, the four minutes run
  # out when `late?`, then the plushies.
  defp played(late?) do
    definition = Stations.with_finished(Stations.definition(), [@gather])
    {e, _} = PublicEvent.new(Data.template(@event), Run.draw(definition, 1), 0)
    {e, _} = PublicEvent.join(e, @player, 1)

    e.definition.sequence
    |> List.flatten()
    |> Enum.take_while(&(&1 != @main))
    |> Enum.reduce(e, fn step, e ->
      {e, _} = PublicEvent.succeed(e, step, 10)
      if late? and step == @gather, do: elem(PublicEvent.fail(e, @timer, 12), 0), else: e
    end)
  end

  test "the four minutes cost their bonus points and nothing else: the station is won either way" do
    in_time = played(false)
    late = played(true)

    assert in_time.objectives[@timer].status == :succeeded
    assert late.objectives[@timer].status == :failed

    bonus = late.objectives[@timer].def.medal_points
    assert bonus > 0

    assert PublicEvent.medal_points(in_time) - PublicEvent.medal_points(late) == bonus,
           "the four minutes' #{bonus} points: #{PublicEvent.medal_points(in_time)} in time, " <>
             "#{PublicEvent.medal_points(late)} late"

    assert in_time.run_wins == %{1 => MapSet.new([@gather])}

    assert late.run_wins == in_time.run_wins,
           "a late Bargain Basement is not won: #{inspect(late.run_wins)}"

    assert Run.time_goal(Stations.definition(), @gather) == nil
  end

  # -- the station's script ------------------------------------------------------------------

  test "the plushies keep hopping until the forty are gathered, whatever the clock says" do
    script = BezgelorWorld.Scripts.Winterfest.BargainBasement

    refute script.station_over?(%{@plushies => :active, @timer => :active})

    refute script.station_over?(%{@plushies => :active, @timer => :failed}),
           "the station is over with its plushies still to gather"

    assert script.station_over?(%{@plushies => :succeeded, @timer => :succeeded})
    assert script.station_over?(%{@plushies => :succeeded, @timer => :failed})
  end

  test "a shopper startles a plushie, which hops away and stays in the store" do
    script = BezgelorWorld.Scripts.Winterfest.BargainBasement
    {cx, _, cz} = script.centre()
    at = {cx, -907.3, cz}

    # Alone, a plushie stays put.
    assert script.hop(at, []) == nil
    assert script.hop(at, [{cx + 20.0, -907.3, cz}]) == nil

    # A shopper within reach: it hops the hop's length straight away from them.
    {x, _, z} = script.hop(at, [{cx + 5.0, -907.3, cz}])
    assert_in_delta x, cx - script.hop_distance(), 0.01
    assert_in_delta z, cz, 0.01
    assert_in_delta :math.sqrt((x - (cx + 5.0)) ** 2 + (z - cz) ** 2), 7.0, 0.01

    # At the store's edge it cannot be chased out of it: the hop comes back in by its own length.
    edge = {cx + script.store_radius() - 1.0, -907.3, cz}
    {ex, _, ez} = script.hop(edge, [{cx + script.store_radius() - 3.0, -907.3, cz}])

    assert :math.sqrt((ex - cx) ** 2 + (ez - cz) ** 2) <= script.store_radius()
    assert ex > cx
  end
end
