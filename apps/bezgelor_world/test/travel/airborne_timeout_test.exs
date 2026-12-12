defmodule BezgelorWorld.Travel.AirborneTimeoutTest do
  @moduledoc """
  The periodic position save asks the zone whether the player is in mid-air, from the player's own
  connection process on the movement path. A save is optional, so a zone too busy to answer at once
  must cost the connection a moment, not the zone's usual 10 s call timeout.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 625

  test "a busy zone counts as mid-air, at once" do
    instance_id = 900_000 + System.unique_integer([:positive])
    {:ok, zone} = InstanceSupervisor.start_instance(@world, instance_id)
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, instance_id) end)

    :ok = :sys.suspend(zone)

    {micros, answer} = :timer.tc(fn -> Instance.airborne?({@world, instance_id}, 1) end)

    :ok = :sys.resume(zone)

    assert answer == true
    assert micros < 1_000_000, "the connection waited #{div(micros, 1000)} ms for the zone"
  end
end
