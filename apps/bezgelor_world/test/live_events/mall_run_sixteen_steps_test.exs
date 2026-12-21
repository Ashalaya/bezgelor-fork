defmodule BezgelorWorld.LiveEvents.MallRunSixteenStepsTest do
  @moduledoc """
  A solo player plays public event 679's own steps, in the order the definition's `sequence` gives
  them, to the end, without touching the timed goals of AutoMania or the Bargain Basement
  (objectives 4527 and 4608, neither of which a step of the sequence names): the event completes.
  What a completed run pays is in `mall_run_pay_test.exs`.

  The file's sequence has eighteen steps: the greeter, its stations' fifteen steps and the showroom
  gather, then the Main Event (the AutoMania station added its gather 4526 and its display count 4568
  with the Chua display 5102 to the sixteen the file had, the display count a step of two
  objectives). The run the mall's zone plays draws three of the event's stations
  (`PublicEvent.Run`); this test plays the file's own eighteen steps instead (`Definitions.get/1`),
  with none of the stations left out, and then the Main Event's three stages as the run's
  `main_event` adds them: the sequence from the greeter to the Proto-Probe's death, played by one
  character.

  Each step succeeds as a group would make it succeed; the Main Event's stages are the kills the
  definition's `credit` names, counted to what its `counts` say.
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679

  # Objectives that no step of the sequence names, and that are never touched here: AutoMania's timed
  # goal (4527), the Bargain Basement's four minutes (4608) and the Last One in Stock station's
  # objectives (4481, 4645), a station that is not in the mall's run.
  @untouched [4527, 4608, 4481, 4645]

  # The event's own steps (`sequence`), the completing objective and the payer's currency.
  @gather 4388
  @main 4577
  @main_event_landing 4578
  @stages [5060, 5061, 5062]

  # The file's sequence: the greeter, the stations' fifteen steps and the showroom gather, then the
  # Main Event's completing objective (the finale's stages come after them, from `run.main_event`).
  # AutoMania's display count is one step with two objectives (4568 and 5102), so the eighteen steps
  # name nineteen objectives.
  @steps 18
  @objectives 19

  @player %{guid: 0x2000_0011, character_id: 0, name: "Solo", class: 1, path: 0, level: 20}

  setup do
    Definitions.reload()
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp definition, do: Definitions.get(@event)

  # The event as the definition gives it (no draw), with the character in it. Its sequence is the
  # file's eighteen steps plus the Main Event's three stages, which is what a run plays after its
  # stations (`Run.draw/2` puts `run.main_event` after them), so each stage opens when the one before
  # it is cleared.
  defp event(character) do
    sequence = definition().sequence ++ Enum.map(@stages, &[&1])
    definition = Map.put(definition(), :sequence, sequence)
    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), definition, 0)

    {e, _out} = PublicEvent.join(e, %{@player | character_id: character.id}, 1)
    e
  end

  # The file's eighteen steps, every one but the Main Event's own: it opens with the gather before it
  # and is completed by its stages, not by a scripted success.
  defp play_steps(e) do
    Enum.reduce(definition().sequence, e, fn step, e ->
      Enum.reduce(step, e, fn id, e ->
        if id == @main, do: e, else: elem(PublicEvent.succeed(e, id, 10), 0)
      end)
    end)
  end

  # Kill the stage's units to the count its objective needs.
  defp clear_stage(e, stage) do
    creatures = Map.get(definition().credit[stage] || %{}, :kill, [])
    n = Map.get(definition().counts, stage, 1)

    creatures
    |> Enum.flat_map(fn creature -> List.duplicate(creature, n) end)
    |> Enum.with_index()
    |> Enum.reduce(e, fn {creature, i}, e ->
      {e, _out} = PublicEvent.unit_killed(e, 8_000_000 + i, creature, [], @player.guid, 20 + i)
      e
    end)
  end

  test "a solo player plays the eighteen steps to the end without the timed goals", %{
    character: character
  } do
    assert length(definition().sequence) == @steps

    # The steps are the greeter to the completing objective: the greeter, its stations' fifteen steps
    # and the showroom gather, then the Main Event. The finale's three stages come after them, from
    # the run's `main_event`, and none of them is one of the eighteen.
    steps = List.flatten(definition().sequence)
    assert length(steps) == @objectives
    assert steps == Enum.uniq(steps), "a step names an objective twice"
    assert hd(steps) == @gather
    assert @main in steps
    assert @main_event_landing in steps
    for stage <- @stages, do: refute(stage in steps, "stage #{stage} is one of the objectives")

    assert List.flatten(Run.main_event(definition().run)) |> Enum.take(-3) == @stages

    # None of the stations' timed goals is one of the steps.
    for id <- @untouched, do: refute(id in steps, "step #{id} is one of the objectives")

    e = event(character)

    # None of them opens on the way either.
    for id <- @untouched,
        do: assert(e.objectives[id].status == :inactive, "objective #{id} opened")

    # The steps open in the file's order, and the finale's first stage opens with the Main Event.
    e = play_steps(e)
    assert e.objectives[@gather].status == :succeeded
    assert e.objectives[@main_event_landing].status == :succeeded

    assert e.objectives[@main].status == :active, "the Main Event did not open"

    # Its three stages open one after another: each opens when the one before it is cleared, so the
    # second and third are shut until then.
    assert e.objectives[5060].status == :active
    assert e.objectives[5061].status == :inactive
    assert e.objectives[5062].status == :inactive

    e = clear_stage(e, 5060)
    assert e.objectives[5060].status == :succeeded

    assert e.objectives[5061].status == :active, "the bots' stage did not open after the turrets"

    assert e.objectives[5062].status == :inactive

    e = clear_stage(e, 5061)
    assert e.objectives[5061].status == :succeeded
    assert e.objectives[5062].status == :active, "the probe's stage did not open after the bots"

    e = clear_stage(e, 5062)

    assert e.status == :success, "the run did not complete: #{e.status}"
    assert e.objectives[@main].status == :succeeded
    for id <- @stages, do: assert(e.objectives[id].status == :succeeded)
  end
end
