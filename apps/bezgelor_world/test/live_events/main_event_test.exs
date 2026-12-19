defmodule BezgelorWorld.LiveEvents.MainEventTest do
  @moduledoc """
  The SuperMall Main Event: what the run ends with (public event 679, world 3094).

  The showroom gather (`4578`, "Everyone gather inside the uphill Main Event Showroom") is followed
  by three stages - the Proto-Turrets (`72396`), the Holiday Hyper-Defense and Hyper-Hammer Bots
  (`68469`, `68472`), and the Patent Pending Proto-Probe (`68468`) - each of which opens its
  objective (`5060`, `5061`, `5062`, the client's "[DEV] Kill first/second/third group") when the one
  before it is cleared, and each of which is one count of the run's completing objective (`4577`,
  "Participate in the SuperMall Main Event ...", a kill cluster of three). The Proto-Probe's death
  ends the run.

  Everything the run counts, opens or pays is read here from the 679 definition and the stage data
  (`designed_live_event_stages.json`), and every unit it counts is checked to be placed: the instance document
  places the turrets, and the stage data places the two bots and the probe.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorData.LiveEventStages
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @mall 3094
  @event 679

  # The showroom gather, the completing objective and the three stages' objectives.
  @gather 4578
  @main 4577
  @stages [5060, 5061, 5062]

  @turrets 72396
  @bots [68469, 68472]
  @probe 68468

  @player %{guid: 0x2000_0001, character_id: 1, name: "Shopper", class: 1, path: 0, level: 20}

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)
  defp run, do: definition().run

  # The Main Event as the run plays it: its steps, the showroom gather, the completing objective and
  # the three stages' data (`Run.main_event_section/2`).
  defp main, do: Run.main_event_section(definition(), @event)

  defp objectives do
    Data.template(@event).objectives |> Enum.map(& &1.id) |> MapSet.new()
  end

  # The units the main event counts, by the instance document or the stage data.
  defp placed do
    instance =
      Instances.spawns(Instances.for_world(@mall), :normal) |> Enum.map(& &1.creature_id)

    MapSet.new(instance ++ LiveEventStages.creature_ids(@event))
  end

  defp event do
    {e, _out} = PublicEvent.new(Data.template(@event), Run.draw(definition(), 20_261_219), 0)
    {e, _} = PublicEvent.join(e, @player, 1)
    e
  end

  # Succeed every step of the drawn run that comes before the main event.
  defp to_main_event(e) do
    before = Enum.drop(e.definition.sequence, -length(Run.main_steps(run())))

    Enum.reduce(before, e, fn step, e ->
      Enum.reduce(step, e, fn oid, e -> elem(PublicEvent.succeed(e, oid, 10), 0) end)
    end)
  end

  # `n` kills of a creature (a kill of a unit nobody holds: the definition's credit names it).
  defp kill(e, creature_id, n) do
    Enum.reduce(1..n//1, {e, []}, fn i, {e, out} ->
      {e, more} = PublicEvent.unit_killed(e, 9_000_000 + i, creature_id, [], @player.guid, 20 + i)
      {e, out ++ more}
    end)
  end

  test "the run gathers in the showroom and ends in the Main Event's three stages" do
    assert main().gather == @gather
    assert main().objective == @main
    assert Enum.map(main().stages, & &1.objective) == @stages

    # Each stage is the units it counts: the turrets, then the two bots, then the probe.
    assert [%{creatures: [@turrets]}, %{creatures: @bots}, %{creatures: [@probe]}] = main().stages

    # The run's steps after the gather are the stages, so the Main Event is what it ends with.
    assert Enum.take(Run.main_steps(run()), 1) == [[@gather]]
    assert List.last(Run.main_steps(run())) == [List.last(@stages)]
  end

  test "each stage's count and what counts toward it are the 679 definition's" do
    assert definition().counts == %{5060 => 4, 5061 => 2, 5062 => 1}
    assert definition().credit[5060].kill == [@turrets]
    assert definition().credit[5061].kill == @bots
    assert definition().credit[5062].kill == [@probe]

    # The completing objective is one count per stage, and it opens with the first of them.
    assert definition().advance_with == %{@main => %{5060 => 1, 5061 => 1, 5062 => 1}}
    assert @main in Map.get(definition().alongside, 5060, [])

    # The guess #408 carried for the completing objective (one kill of a Corrupted Securobot) is gone:
    # the stages count it now, so one station's units cannot end the run.
    refute 68_922 in Map.get(definition().credit[@main] || %{kill: []}, :kill, [])
  end

  test "the first stage opens when the showroom gathering is done, and clears the next" do
    e = event() |> to_main_event()

    assert e.objectives[@gather].status == :active
    assert e.objectives[@main].status == :inactive

    {e, _out} = PublicEvent.succeed(e, @gather, 20)
    assert e.objectives[5060].status == :active
    assert e.objectives[@main].status == :active
    assert e.objectives[5061].status == :inactive
    assert e.objectives[5062].status == :inactive

    # Four turrets: the stage is cleared, the bots' objective opens, and the run counts one.
    {e, _out} = kill(e, @turrets, 4)
    assert e.objectives[5060].status == :succeeded
    assert e.objectives[5061].status == :active
    assert e.objectives[5062].status == :inactive
    assert e.objectives[@main].count == 1

    # The two bots, one each.
    {e, _out} = kill(e, hd(@bots), 1)
    assert e.objectives[@main].count == 1
    {e, _out} = kill(e, List.last(@bots), 1)
    assert e.objectives[5061].status == :succeeded
    assert e.objectives[5062].status == :active
    assert e.objectives[@main].count == 2
  end

  test "the Proto-Probe's death ends the run" do
    e = event() |> to_main_event()
    {e, _out} = PublicEvent.succeed(e, @gather, 20)
    {e, _out} = kill(e, @turrets, 4)
    {e, _out} = kill(e, hd(@bots), 1)
    {e, _out} = kill(e, List.last(@bots), 1)

    {e, out} = PublicEvent.unit_killed(e, 9_999_999, @probe, [], @player.guid, 60)

    assert e.objectives[5062].status == :succeeded
    assert e.objectives[@main].status == :succeeded
    assert e.status == :success
    assert {:transition, {:finished, :success}} in out
  end

  test "the units it counts are placed: the instance document or the main event's stage data" do
    relied =
      definition().credit
      |> Enum.flat_map(fn {_o, c} -> c.kill ++ c.activate ++ c.interact end)
      |> Kernel.++(Enum.flat_map(main().stages, & &1.creatures))
      |> Enum.uniq()

    assert relied != []
    for id <- relied, do: assert(id in placed(), "creature #{id} stands nowhere in the mall")

    # (the stage data names the units and what each stage counts; the instance document places them)
    assert LiveEventStages.creature_ids(@event) != []
  end

  test "every objective the main event names is the event's own" do
    known = objectives()

    named =
      ([main().gather, main().objective] ++
         Enum.map(main().stages, & &1.objective) ++
         Map.keys(definition().advance_with) ++
         Enum.flat_map(definition().advance_with, fn {_id, m} -> Map.keys(m) end) ++
         Map.keys(definition().credit))
      |> Enum.uniq()

    for id <- Enum.uniq(named),
        do: assert(id in known, "objective #{id} is not event #{@event}'s")
  end

  test "each stage is announced with the line the client's data gives it" do
    e = event() |> to_main_event()

    # The gather's success opens the first stage, and the stage's line goes out with it.
    {_e, out} = PublicEvent.succeed(e, @gather, 20)

    # The first stage opens with its line (637568, the Proto-Turret sales pitch), sent to the members.
    assert {:ok, text} = BezgelorData.get_text(637_568)
    assert text =~ "Proto"

    assert Enum.any?(
             out,
             &match?(
               {:members,
                %BezgelorProtocol.Packets.World.ServerStoryTextUnit{
                  text_id: 637_568,
                  text_bubble: false
                }},
               &1
             )
           ),
           "the first stage was not announced: #{inspect(out, limit: 8)}"

    # Each stage's own line, in the stage data as the client has it.
    assert LiveEventStages.line(@event, 5060) == 637_568
    assert LiveEventStages.line(@event, 5061) == 637_567
    assert LiveEventStages.line(@event, 5062) == 637_566

    for line <- [637_567, 637_566], do: assert({:ok, _} = BezgelorData.get_text(line))
    assert LiveEventStages.text(637_566) =~ "Proto-Probes"
  end

  test "the run's payment is data: ColdCash, 10 a station and 25 for the Main Event, a day" do
    # (the JSON file's own keys: the amounts are the data's, not the code's)
    assert run().reward == %{
             "currency" => 9,
             "station" => 10,
             "main_event" => 25,
             "period" => "daily"
           }
  end
end
