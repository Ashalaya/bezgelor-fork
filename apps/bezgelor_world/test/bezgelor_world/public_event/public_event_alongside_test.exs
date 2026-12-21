defmodule BezgelorWorld.PublicEvent.AlongsideTest do
  @moduledoc """
  The definition key `alongside`: objectives that become active with another, outside the sequence.
  The Last Resistance (142) is the template, its three objectives (773, 774, 308) built from the
  client tables; the definition in each test decides what activates with what.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 3}
  @contractor 31_895

  # A definition of event 142 with the keys a test adds (`alongside`, here).
  defp definition(extra \\ %{}) do
    Definitions.parse(%{
      "events" => [
        Map.merge(
          %{
            "id" => 142,
            "anchor" => [0.0, 0.0, 0.0],
            "radius" => 60,
            "sequence" => [[773], [774], [308]]
          },
          extra
        )
      ]
    })
    |> Map.get(142)
  end

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  defp statuses(out) do
    for {:members,
         %World.ServerPublicEventObjectiveUpdate{objective: %{id: id, status: %{status: status}}}} <-
          out,
        do: {id, status}
  end

  # Kill the five Megatech Contractors of 773 (the step the event starts with).
  defp kill_contractors(e) do
    e =
      Enum.reduce(1..5, e, fn g, e ->
        elem(PublicEvent.add_unit(e, g, 773, %{creature_id: @contractor, spawned: true}), 0)
      end)

    Enum.reduce(1..5, {e, []}, fn g, {e, out} ->
      {e, more} = PublicEvent.unit_killed(e, g, @contractor, [], @player.guid, 1_000)
      {e, out ++ more}
    end)
  end

  test "without the key an objective the sequence has not reached is inactive, as before" do
    {e, _out} = PublicEvent.new(Data.template(142), definition(), 0)

    assert e.objectives[773].status == :active
    assert e.objectives[774].status == :inactive
    assert e.objectives[308].status == :inactive
  end

  test "an objective listed alongside an initial objective is active with it, and the sequence is not advanced" do
    {e, out} =
      PublicEvent.new(Data.template(142), definition(%{"alongside" => %{"773" => [308]}}), 0)

    assert e.objectives[773].status == :active
    assert e.objectives[308].status == :active
    # The next step of the sequence waits for its own step: 773 has not succeeded.
    assert e.objectives[774].status == :inactive
    assert {:objective, 308, :active, 0} in transitions(out)
    assert {308, :active} in statuses(out)

    # A member is told about the objective like any other.
    {_e, join_out} = PublicEvent.join(e, @player, 10)

    assert [%World.ServerPublicEventStart{objectives: objectives}] =
             for({:send, _, %World.ServerPublicEventStart{} = p} <- join_out, do: p)

    assert Enum.sort(for(%{status: %{status: :active}, id: id} <- objectives, do: id)) == [
             308,
             773
           ]
  end

  test "it applies when its own objective opens, not before" do
    {e, _} =
      PublicEvent.new(Data.template(142), definition(%{"alongside" => %{"774" => [308]}}), 0)

    assert e.objectives[308].status == :inactive

    {e, out} = kill_contractors(e)
    assert e.objectives[774].status == :active
    assert e.objectives[308].status == :active
    assert {:objective, 308, :active, 0} in transitions(out)
  end

  test "the sequence still runs as it did: 773, then 774, then 308" do
    {e, _} =
      PublicEvent.new(Data.template(142), definition(%{"alongside" => %{"773" => [308]}}), 0)

    {e, _} = kill_contractors(e)

    assert e.objectives[773].status == :succeeded
    assert e.objectives[774].status == :active
    # 308 opened alongside 773 and is still waiting for its own kills.
    assert e.objectives[308].status == :active
    assert e.status == :active
  end

  test "an objective listed alongside one that never opens stays inactive" do
    {e, _} =
      PublicEvent.new(Data.template(142), definition(%{"alongside" => %{"308" => [774]}}), 0)

    assert e.objectives[774].status == :inactive
    assert e.objectives[308].status == :inactive
  end
end
