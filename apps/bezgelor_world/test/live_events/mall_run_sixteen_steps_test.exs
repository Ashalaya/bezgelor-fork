defmodule BezgelorWorld.LiveEvents.MallRunSixteenStepsTest do
  @moduledoc """
  A solo player plays public event 679's sixteen steps, in the order the definition's `sequence`
  gives them, to the end, without touching a station of AutoMania, Bargain Basement or Last One in
  Stock (objectives 4527, 4608 and 4481/4645, none of which a step of the sequence names): the event
  completes, the Main Event pays its 25 ColdCash once for the day, no station the player did not
  play pays, and a second run the same day pays nothing more.

  The run the mall's zone plays draws five of the event's stations (`PublicEvent.Run`); this test
  plays the file's own sixteen steps instead (`Definitions.get/1`), with none of the stations left
  out, and then the Main Event's three stages as the run's `main_event` adds them: the sequence from
  the greeter to the Proto-Probe's death, played by one character.

  Each step succeeds as a group would make it succeed; the Main Event's stages are the kills the
  definition's `credit` names, counted to what its `counts` say.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.RunRewards
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679

  # The stations of the event's other mini-events: not in the sixteen steps, never touched here.
  @untouched [4527, 4608, 4481, 4645]

  # The event's own sixteen steps (`sequence`), the completing objective and the payer's currency.
  @gather 4388
  @main 4577
  @main_event_landing 4578
  @stages [5060, 5061, 5062]
  @cold_cash 9

  @player %{guid: 0x2000_0011, character_id: 0, name: "Solo", class: 1, path: 0, level: 20}

  setup do
    Definitions.reload()
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp definition, do: Definitions.get(@event)

  # The event as the definition gives it (no draw), with the character in it. Its sequence is the
  # file's sixteen steps plus the Main Event's three stages, which is what a run plays after its
  # stations (`Run.draw/2` puts `run.main_event` after them), so each stage opens when the one before
  # it is cleared.
  defp event(character) do
    sequence = definition().sequence ++ Enum.map(@stages, &[&1])
    definition = Map.put(definition(), :sequence, sequence)
    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), definition, 0)

    {e, _out} = PublicEvent.join(e, %{@player | character_id: character.id}, 1)
    e
  end

  # Play the sixteen steps in order (a step succeeds as a group makes it succeed), then the Main
  # Event: its three stages, in the order the stage data gives them, whose units are killed to their
  # counts (`credit`, `counts`). Each stage clears the next; the last clears 4577 itself, which is the
  # step the client counts them into (`advance_with`, one per stage).
  defp play(e), do: e |> play_steps() |> play_stages()

  # The file's sixteen steps, every one but the Main Event's own: it opens with the gather before it
  # and is completed by its stages, not by a scripted success.
  defp play_steps(e) do
    Enum.reduce(definition().sequence, e, fn step, e ->
      Enum.reduce(step, e, fn id, e ->
        if id == @main, do: e, else: elem(PublicEvent.succeed(e, id, 10), 0)
      end)
    end)
  end

  # The finale's three stages, in the order the run plays them (`Run.main_event_section/2`, the stage
  # data's own order).
  defp play_stages(e) do
    Enum.reduce(Run.main_event_section(definition(), @event).stage_objectives, e, fn stage, e ->
      clear_stage(e, stage)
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

  test "a solo player plays the sixteen steps to the end without the other stations", %{
    character: character
  } do
    assert length(definition().sequence) == 16

    # The steps are the greeter to the completing objective: the greeter, the fourteen station steps,
    # the showroom gather and the Main Event. The finale's three stages come after them, from the
    # run's `main_event`, and none of them is one of the sixteen.
    steps = List.flatten(definition().sequence)
    assert length(steps) == 16
    assert hd(steps) == @gather
    assert @main in steps
    assert @main_event_landing in steps
    for stage <- @stages, do: refute(stage in steps, "stage #{stage} is one of the sixteen steps")

    assert List.flatten(Run.main_event(definition().run)) |> Enum.take(-3) == @stages

    # None of the other mini-events' objectives is one of the sixteen steps.
    for id <- @untouched, do: refute(id in steps, "step #{id} is one of the sixteen")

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

  test "the Main Event pays 25 once a day; no station the player did not play pays, and a second run pays nothing more",
       %{character: character} do
    now = ~U[2026-12-19 12:00:00Z]

    e = event(character) |> play()

    assert e.status == :success, "the run did not complete: #{e.status}"

    # The 25 ColdCash, once for the day.
    assert {:ok, [{:currency, @cold_cash, 25}]} =
             Run.reward(definition(), character.id, @main, now)

    assert {:ok, []} = Run.reward(definition(), character.id, @main, now)
    assert MapSet.member?(RunRewards.paid_today(character.id, now), @main)

    # The stations the player did play paid, each once, and only theirs.
    played = Enum.flat_map(definition().run.stations, &List.flatten/1)

    for step <- played, Run.completes?(definition(), step) do
      assert {:ok, _} = Run.reward(definition(), character.id, step, now)
      assert {:ok, []} = Run.reward(definition(), character.id, step, now)
    end

    # The other mini-events' stations pay nothing: the player never played them.
    for id <- @untouched do
      assert {:ok, []} = Run.reward(definition(), character.id, id, now),
             "objective #{id} pays though the player never played it"
    end

    # So do the steps in the middle of a station and the Main Event's stages on their own.
    for step <- played, not Run.completes?(definition(), step) do
      assert {:ok, []} = Run.reward(definition(), character.id, step, now)
    end

    for stage <- @stages do
      assert {:ok, []} = Run.reward(definition(), character.id, stage, now)
    end

    # A second run the same day pays nothing more.
    assert event(character) |> play() |> Map.get(:status) == :success

    assert {:ok, []} = Run.reward(definition(), character.id, @main, now)

    for step <- played, Run.completes?(definition(), step) do
      assert {:ok, []} = Run.reward(definition(), character.id, step, now)
    end
  end

  test "the gather the run opens with is not itself a station's pay", %{character: character} do
    now = ~U[2026-12-19 12:00:00Z]

    # The showroom gather and the Main Event's landing are steps, not stations: they pay nothing.
    for step <- [@gather, @main_event_landing] do
      assert {:ok, []} = Run.reward(definition(), character.id, step, now)
    end

    assert {:ok, _} = Run.reward(definition(), character.id, @main, now)
  end
end
