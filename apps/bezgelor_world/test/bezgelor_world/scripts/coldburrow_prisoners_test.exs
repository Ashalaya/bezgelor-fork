defmodule BezgelorWorld.Scripts.ColdburrowPrisonersTest do
  @moduledoc """
  Coldburrow Cavern had two of the retail prisoners of "Indigenous Intelligence" (3668, objective
  4745): two Skeech cocoons (Imprisoned Survivor 14124) and no Exile (Captured Exile Survivor
  12487/12488). In retail five Exiles sat free (a sixth placed in the client by a community tester) (three by the Xenobreeder, two at the fire) and every
  other prisoner hung in a cocoon: `BezgelorWorld.Scripts.ColdburrowPrisoners` places them so.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.ColdburrowPrisoners, as: P

  test "thirteen archive spots: five free Exiles, six new cocoons, two captured cocoons; one Exile placed in the client" do
    assert length(P.spots()) == 13
    assert length(P.free_spots()) == 6
    assert Enum.all?(Enum.take(P.free_spots(), 5), &(&1 in P.spots()))
    assert {5044.15, -715.31, -5755.46} in P.free_spots()
    assert_in_delta P.free_yaw(5), -18.44 * :math.pi() / 180, 1.0e-9
    assert P.free_yaw(0) == 0.0
    assert length(P.cocoon_spots()) == 6
    assert MapSet.disjoint?(MapSet.new(P.free_spots()), MapSet.new(P.cocoon_spots()))
    refute {4965.5, -705.5, -5666.5} in P.cocoon_spots()
  end

  test "load spawns six Exiles and six cocoons, none on another" do
    {actions, _} = P.on_load(nil)
    spawns = for {:spawn, id, pos, _opts} <- actions, do: {id, pos}
    assert Enum.count(spawns, fn {id, _} -> id in [12_487, 12_488] end) == 6
    assert Enum.count(spawns, fn {id, _} -> id == 14_124 end) == 6
    assert length(Enum.uniq_by(spawns, &elem(&1, 1))) == 12
    assert Enum.count(actions, &match?({:set_flags, _, %{passive: true}}, &1)) == 12
  end
end
