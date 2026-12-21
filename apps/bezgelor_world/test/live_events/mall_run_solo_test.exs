defmodule BezgelorWorld.LiveEvents.MallRunSoloTest do
  @moduledoc """
  A solo player plays a drawn run of the SuperMall (public event 679) from its first step to its
  last, touching none of the stations of AutoMania or Last One in Stock (objectives 4527, 4481 and
  4645, which no station of the 679 definition's `run` names): the run still
  completes. What a completed run pays is in `mall_run_pay_test.exs`.

  The steps are the drawn run's `sequence` (the opening, the finished stations drawn, the Main Event),
  succeeded in order as a script or a group would, with the Main Event's stages counting what the
  definition's `credit` names.
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  # The stations of the event's other mini-events: not part of a drawn run, and never touched here.
  @untouched [4527, 4481, 4645]
  @main 4577

  @player %{guid: 0x2000_0009, character_id: 0, name: "Solo", class: 1, path: 0, level: 20}

  setup do
    Definitions.reload()
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp definition, do: Definitions.get(@event)

  # A run started for the test's character, and the player in it.
  defp event(seed, character) do
    drawn = Run.draw(definition(), seed)
    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
    {e, _} = PublicEvent.join(e, %{@player | character_id: character.id}, 1)
    {e, drawn}
  end

  # Succeed every step of the drawn run in order: a gather or a station by its success, the Main
  # Event's stages by the units their credit names.
  defp play(e) do
    Enum.reduce(e.definition.sequence, e, fn step, e ->
      Enum.reduce(step, e, fn id, e ->
        {e, _out} = PublicEvent.succeed(e, id, 10)

        case Map.get(definition().credit, id) do
          %{kill: [creature | _]} when id in [5060, 5061, 5062] ->
            n = Map.get(definition().counts, id, 1)

            Enum.reduce(1..n//1, e, fn i, e ->
              {e, _out} =
                PublicEvent.unit_killed(e, 9_000_000 + i, creature, [], @player.guid, 20 + i)

              e
            end)

          _ ->
            e
        end
      end)
    end)
  end

  test "a solo run of the drawn sequence completes without the other stations", %{
    character: character
  } do
    {e, _drawn} = event(424_242, character)

    # The other stations' objectives never open in this run.
    played = List.flatten(e.definition.sequence)

    assert Enum.all?(@untouched, fn id -> id not in played end)

    e = play(e)

    assert e.status == :success, "the run did not complete: #{e.status}"
    assert e.objectives[@main].status == :succeeded
  end
end
