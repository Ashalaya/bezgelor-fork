defmodule BezgelorWorld.LiveEvents.MallShopRegistryTest do
  @moduledoc """
  The registry's entry for the Shop Till You Drop (station 4603) loses the station as the game does:
  the 250 s goal (4602) fails, and the count (4601) then succeeds with what was banked, so the run can
  go on. The mall run tests lose the first timed station a seed draws, which for most seeds is the
  Bargain Basement and not the Shop, so this test pins the Shop's loss on a run that draws only it.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  @shop 4603
  @goal 4602
  @count 4601

  test "the registry loses the Shop as the game does: its goal fails, and its count succeeds so the run goes on" do
    definition = Stations.with_finished(Definitions.get(@event), [@shop])
    drawn = Run.draw(definition, 1)
    {e, out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

    {e, _out} = Stations.lose({e, out}, @shop)

    assert e.objectives[@goal].status == :failed,
           "the Shop's goal (#{@goal}) did not fail: #{inspect(e.objectives[@goal])}"

    assert e.objectives[@count].count == 80,
           "the Shop's count is #{e.objectives[@count].count}, not 80: the station did not go on to eighty"

    assert e.objectives[@count].status == :succeeded,
           "the Shop's count (#{@count}) did not succeed, so the run cannot go on: " <>
             inspect(e.objectives[@count])
  end
end
