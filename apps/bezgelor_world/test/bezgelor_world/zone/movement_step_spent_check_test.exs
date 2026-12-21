defmodule BezgelorWorld.Zone.MovementStepSpentCheckTest do
  @moduledoc """
  A movement step asks whether an inert unit is spent for the player (`inert_unit_spent?/4` in
  `Zone.Instance`) only for the units the step crosses. That check walks the player's quest log and
  looks the creature up; the crossing test is arithmetic. With the check first, every step of every
  player ran it for every inert unit of the zone: 5,760 times in 20 steps in world 51 (292 units),
  and a step took 7.7 ms where it takes 0.2 ms.

  It counts calls, not time, so it does not depend on the machine. The units are put in the zone's
  state by hand: it needs no client tables.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag :no_client_data

  @check {Instance, :inert_unit_spent?, 4}
  @units 300
  @steps 20
  # Across the column of a unit: its radius and height in metres.
  @column {2.0, 4.0}

  setup do
    zone = start_zone()
    pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

    # A row of units 10 m apart, 50 m beside the line the player walks, and one on that line.
    beside = for n <- 1..@units, do: {{n * 10.0, 0.0, 50.0}, {1_000_000 + n, 1, @column}}
    ahead = {{100.0, 0.0, 0.0}, {2_000_000, 1, @column}}
    :sys.replace_state(pid, &%{&1 | inert_units: [ahead | beside]})

    guid = enter(zone, connection(), position: {0.0, 0.0, 0.0})

    # A private function: the pattern has to find it, or the test would count nothing for ever.
    assert :erlang.trace_pattern(@check, true, [:local]) == 1,
           "#{inspect(@check)} is gone: point this test at the check that replaced it"

    on_exit(fn -> :erlang.trace_pattern(@check, false, [:local]) end)

    {:ok, zone: zone, pid: pid, guid: guid}
  end

  # The unit ids the zone asked the spent check for while `fun` ran.
  defp checked(zone, pid, fun) do
    1 = :erlang.trace(pid, true, [:call])
    fun.()
    # The casts before this call are handled.
    _ = Instance.info(zone)
    1 = :erlang.trace(pid, false, [:call])
    ref = :erlang.trace_delivered(pid)
    assert_receive {:trace_delivered, ^pid, ^ref}, 5_000
    collect([])
  end

  defp collect(acc) do
    receive do
      {:trace, _pid, :call, {Instance, :inert_unit_spent?, [_state, _guid, unit_id, _creature]}} ->
        collect([unit_id | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "steps that cross no unit ask for none", %{zone: zone, pid: pid, guid: guid} do
    asked =
      checked(zone, pid, fn ->
        for n <- 1..@steps, do: Instance.player_moved(zone, guid, {n * 1.0, 0.0, 0.0}, nil)
      end)

    assert asked == [],
           "#{length(asked)} spent checks in #{@steps} steps that crossed none of the #{@units + 1} units"
  end

  test "a step through one unit asks for that unit only", %{zone: zone, pid: pid, guid: guid} do
    Instance.player_moved(zone, guid, {95.0, 0.0, 0.0}, nil)
    _ = Instance.info(zone)

    asked =
      checked(zone, pid, fn -> Instance.player_moved(zone, guid, {105.0, 0.0, 0.0}, nil) end)

    assert asked == [2_000_000]
  end
end
