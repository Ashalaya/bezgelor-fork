defmodule BezgelorWorld.Scripts.EverstarRadioactivePoolsTest do
  @moduledoc """
  The Radioactive Pools of the Everstar Grove hurt no one: a player could stand in the green waste
  round the Dawngrazer Rampage vista forever. Now a radiation meter fills and poisons them
  (`BezgelorWorld.Scripts.EverstarRadioactivePools`).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Scripts.EverstarRadioactivePools
  alias BezgelorWorld.Zone.Instance

  @pool {-666.2, -974.7, -3169.9}
  @dry {-686.9, -974.7, -3161.9}

  setup do
    zone =
      start_zone(
        world_id: 990,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, EverstarRadioactivePools, nil}]
      )

    {:ok, zone: zone}
  end

  defp pulse(zone, n),
    do: for(_ <- 1..n, do: trigger(zone, "EverstarRadioactivePools", :on_timer, [:pulse, nil]))

  # {health, max_health}: the player's maximum is their level's, whatever `enter/3` was given.
  defp health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    {e.health, e.max_health}
  end

  @tag skip: @needs_client_data
  test "in a pool the meter appears, and past its first threshold the poison hurts", %{zone: zone} do
    guid = enter(zone, connection(), position: @pool, health: 10_000)
    collect_packets(200)

    pulse(zone, 1)
    await_packet(:server_hazard_action)
    await_packet(:server_hazard_list)

    # 10 (the first threshold) after five seconds: Radiation Poison T1, 2% a second.
    pulse(zone, 6)
    assert await_spell_start([50_276], 2_000)

    assert eventually(
             fn ->
               {h, max} = health(zone, guid)
               h < max
             end,
             3_000
           )
  end

  # The client's ServerHazardAction handler (Enable, Remove, Updated) only finds a hazard its
  # ServerHazardList handler has added; for an unknown hazard it fails the message ("Failure
  # handling network message", a grey screen), so the list must come first.
  @tag skip: @needs_client_data
  test "the hazard's list reaches the client before its first action", %{zone: zone} do
    enter(zone, connection(), position: @pool, health: 10_000)
    collect_packets(200)

    pulse(zone, 1)
    Process.sleep(300)

    names =
      collect_packets(300)
      |> Enum.map(&elem(&1, 0))
      |> Enum.filter(&(&1 in [:server_hazard_list, :server_hazard_action]))

    assert names != []
    assert hd(names) == :server_hazard_list
  end

  @tag skip: @needs_client_data
  test "beside the pools nothing happens", %{zone: zone} do
    guid = enter(zone, connection(), position: @dry, health: 10_000)
    collect_packets(200)
    pulse(zone, 8)
    Process.sleep(300)

    refute Enum.any?(collect_packets(300), &match?({:server_hazard_list, _}, &1))
    assert {max, max} = health(zone, guid)
  end
end
