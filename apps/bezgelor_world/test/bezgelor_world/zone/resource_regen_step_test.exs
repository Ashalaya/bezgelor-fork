defmodule BezgelorWorld.Zone.ResourceRegenStepTest do
  @moduledoc """
  GitHub #2012 (report 2571): a Stalker's Suit Power filled once a second, in one step, so its bar
  looked slow. Class resources now refill every 500 ms in half-size steps (as shields do,
  ShieldTickTime 500 ms); the per-second total is the same (designed; docs/design/designed-values.md).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {1000.0, 10.0, 1000.0}
  @stalker 5
  # Resource3: a Stalker's Suit Power.
  @suit_power 8

  @moduletag timeout: 60_000

  setup do
    world_id = 941_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Stalker"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  defp pid(zone), do: Instance.via_tuple(elem(zone, 0), elem(zone, 1))

  defp suit_power(zone, guid),
    do: Map.get(Map.get(Instance.spell_state(zone, guid), :vitals, %{}), @suit_power, 0.0)

  test "Suit Power refills in steps every half second, at the same rate per second", %{zone: zone} do
    player = enter_player(zone, 1, class: @stalker, position: @pos, health: 100_000)
    assert suit_power(zone, player) > 0

    :sys.replace_state(pid(zone), fn state ->
      update_in(state.player_info[player][:vitals], &Map.put(&1, @suit_power, 0.0))
    end)

    # Sample every 50 ms for 2.2 s: the distinct values it passed through.
    samples =
      for _ <- 1..44 do
        Process.sleep(50)
        suit_power(zone, player)
      end

    steps = samples |> Enum.dedup() |> Enum.reject(&(&1 == 0.0))

    # 7 a second (property 19 = 0.07 of a maximum of 100, retail's rate, #2530): about 3.5 a
    # step, four or more steps.
    assert length(steps) >= 4, inspect(steps)
    [first | _] = steps
    assert_in_delta first, 3.5, 0.2
    assert_in_delta List.last(samples) / length(steps), 3.5, 0.2
  end
end
