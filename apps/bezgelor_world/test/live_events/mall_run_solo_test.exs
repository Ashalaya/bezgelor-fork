defmodule BezgelorWorld.LiveEvents.MallRunSoloTest do
  @moduledoc """
  A solo player plays a drawn run of the SuperMall (public event 679) from its first step to its
  last, touching none of the stations of AutoMania, Bargain Basement or Last One in Stock (objectives
  4527, 4608, 4481 and 4645, which no station of the 679 definition's `run` names): the run still
  completes, the Main Event pays 25 ColdCash once for the day, no station pays for a station the run
  did not play, and a second run the same day pays nothing more.

  The steps are the drawn run's `sequence` (the opening, the five stations drawn, the Main Event),
  succeeded in order as a script or a group would, with the Main Event's stages counting what the
  definition's `credit` names.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.RunRewards
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  # The stations of the event's other mini-events: not part of a drawn run, and never touched here.
  @untouched [4527, 4608, 4481, 4645]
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

  test "the Main Event pays 25 once for the day, no station pays, and a second run pays nothing more",
       %{character: character} do
    now = ~U[2026-12-19 12:00:00Z]
    {e, drawn} = event(424_242, character)
    e = play(e)
    assert e.status == :success

    # The steps the run played: its five stations and the Main Event.
    stations = drawn.stations |> Enum.map(&List.flatten/1) |> Enum.map(&List.first/1)
    assert length(stations) == 5

    # The Main Event pays, once.
    assert {:ok, actions} = Run.reward(definition(), character.id, @main, now)
    assert actions == [{:currency, 9, 25}]
    assert {:ok, []} = Run.reward(definition(), character.id, @main, now)

    # What the run did not play pays nothing: the other mini-events' stations, a station's optional
    # objectives and the Main Event's stages (which pay with the Main Event itself).
    not_played =
      Enum.uniq(
        @untouched ++
          Map.keys(definition().alongside) ++
          (Enum.flat_map(drawn.stations, &List.flatten/1) -- [])
      )
      |> Enum.reject(&(&1 in Run.station_steps(definition())))

    assert not_played != []

    for step <- not_played -- List.flatten(drawn.stations) do
      assert {:ok, []} = Run.reward(definition(), character.id, step, now),
             "step #{step} was never played but pays"
    end

    for stage <- [5060, 5061, 5062] do
      assert {:ok, []} = Run.reward(definition(), character.id, stage, now)
    end

    # A second run the same day pays nothing more, the Main Event neither.
    {second, _} = event(777_777, character)
    _second = play(second)

    assert {:ok, []} = Run.reward(definition(), character.id, @main, now)

    for step <- List.flatten(drawn.stations) do
      assert {:ok, _} = Run.reward(definition(), character.id, step, now)
      assert {:ok, []} = Run.reward(definition(), character.id, step, now)
    end

    assert MapSet.member?(RunRewards.paid_today(character.id, now), @main)
  end
end
