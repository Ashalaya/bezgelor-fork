defmodule BezgelorWorld.PublicEvent.SucceedWithTest do
  @moduledoc """
  The definition key `succeed_with`: objectives that succeed with another one while they are still active.
  The Last Resistance (142) is the template, its three objectives (773, 774, 308) built from the client tables;
  each test's definition decides which objectives succeed with which.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 3}
  @contractor 31_895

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
         %World.ServerPublicEventObjectiveStatusUpdate{
           objective_id: id,
           status: %{status: status}
         }} <- out,
        do: {id, status}
  end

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

  test "without the key a success completes only its own objective, as before" do
    {e, _out} = PublicEvent.new(Data.template(142), definition(), 0)
    {e, out} = kill_contractors(e)

    assert e.objectives[773].status == :succeeded
    assert e.objectives[774].status == :active
    assert e.objectives[308].status == :inactive
    assert e.status == :active
    assert {:objective, 773, :succeeded, 5} in transitions(out)
  end

  test "an active objective listed in succeed_with succeeds with the one that completes, in the same output" do
    {e, _} =
      PublicEvent.new(Data.template(142), definition(%{"alongside" => %{"773" => [308]}}), 0)

    e = %{e | definition: Map.put(e.definition, :succeed_with, %{774 => [308]})}
    {e, _} = kill_contractors(e)
    assert e.objectives[773].status == :succeeded
    assert e.objectives[774].status == :active
    assert e.objectives[308].status == :active

    {e, out} = PublicEvent.succeed(e, 774, 2_000)

    assert e.objectives[774].status == :succeeded
    assert e.objectives[308].status == :succeeded
    assert {308, :succeeded} in statuses(out)
    assert {:objective, 308, :succeeded, 0} in transitions(out)
    # 308 carries the completes-the-event flag: the event ends with them, once.
    assert e.status == :success
    assert Enum.count(transitions(out), &match?({:finished, :success}, &1)) == 1
  end

  test "an objective that is not active is left alone: the key does not open it" do
    {e, _} =
      PublicEvent.new(Data.template(142), definition(%{"succeed_with" => %{"773" => [308]}}), 0)

    assert e.objectives[308].status == :inactive

    {e, _} = kill_contractors(e)
    assert e.objectives[308].status == :inactive
  end

  test "an objective that already succeeded is not sent a second time" do
    {e, _} =
      PublicEvent.new(Data.template(142), definition(%{"succeed_with" => %{"774" => [773]}}), 0)

    {e, out} = kill_contractors(e)
    assert e.objectives[773].status == :succeeded
    assert e.objectives[774].status == :active

    # 774's own success lists 773, which has already succeeded: nothing is sent for it.
    e = %{e | objectives: Map.put(e.objectives, 308, %{e.objectives[308] | status: :active})}
    {_e, out2} = PublicEvent.succeed(e, 774, 2_000)
    refute {:objective, 773, :succeeded, 5} in transitions(out2)
    refute {773, :succeeded} in statuses(out2)
    assert {:objective, 774, :succeeded, 0} in transitions(out ++ out2)
  end
end
