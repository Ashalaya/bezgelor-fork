defmodule BezgelorWorld.PublicEvent.RookieChallengeTest do
  @moduledoc """
  The rookie challenge ("Guide the rookie through the dungeon for extra rewards!", 15 Script
  objectives of the dungeons and adventures): active once the event has a member who never
  finished it and one who has, and succeeds with the event.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  # Stormtalon's Lair: event 145, its rookie challenge 5177.
  @event 145
  @rookie_challenge 5177

  @veteran %{guid: 0x2000_0001, character_id: 1, name: "Veteran", class: 1, path: 0, level: 20, rookie: false}
  @rookie %{guid: 0x2000_0002, character_id: 2, name: "Rookie", class: 2, path: 1, level: 20, rookie: true}

  defp event do
    {e, _out} = PublicEvent.new(Data.template(@event), Definitions.get(@event), 0)
    e
  end

  defp status(e), do: e.objectives[@rookie_challenge].status

  test "the 15 rookie challenges are recognised by their text, and no other objective" do
    ids =
      for id <- [145, 148, 161, 166, 667, 594, 419, 179, 158, 146, 53, 673, 173, 174],
          t = Data.template(id),
          t != nil,
          o <- t.objectives,
          PublicEvent.rookie_objective?(o),
          do: o.id

    assert Enum.sort(ids) == [5177, 5178, 5179, 5180, 5181, 5182, 5183, 5184, 5185, 5186, 5187, 5188, 5196, 5197]
    refute Enum.any?(Data.template(@event).objectives, &(&1.id != @rookie_challenge and PublicEvent.rookie_objective?(&1)))
  end

  test "a rookie with a veteran turns the challenge on, and it succeeds with the event" do
    e = event()
    assert status(e) == :inactive

    {e, _} = PublicEvent.join(e, @veteran, 10)
    assert status(e) == :inactive

    {e, _out} = PublicEvent.join(e, @rookie, 20)
    assert status(e) == :active

    {e, _} = PublicEvent.finish(e, :success, 1_000)
    assert status(e) == :succeeded
  end

  test "veterans only, or rookies only: the challenge stays off" do
    {e, _} = PublicEvent.join(event(), @veteran, 10)
    {e, _} = PublicEvent.join(e, %{@veteran | guid: 0x2000_0003, character_id: 3}, 10)
    assert status(e) == :inactive

    {e, _} = PublicEvent.join(event(), @rookie, 10)
    {e, _} = PublicEvent.join(e, %{@rookie | guid: 0x2000_0004, character_id: 4}, 10)
    assert status(e) == :inactive

    {e, _} = PublicEvent.finish(e, :success, 1_000)
    assert status(e) == :inactive
  end

  test "a failed event does not complete it" do
    {e, _} = PublicEvent.join(event(), @veteran, 10)
    {e, _} = PublicEvent.join(e, @rookie, 10)
    {e, _} = PublicEvent.finish(e, :failure, 1_000)
    assert status(e) == :active
  end
end
