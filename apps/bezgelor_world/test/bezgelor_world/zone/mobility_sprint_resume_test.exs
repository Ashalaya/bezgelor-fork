defmodule BezgelorWorld.Zone.MobilitySprintResumeTest do
  @moduledoc """
  A sprint key still held when combat ends sprints again (`BezgelorWorld.Zone.Mobility`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Mobility

  @out %{in_combat?: false, mounted?: false, dead?: false}

  defp run_held_through_fight do
    %{guid: 7, auras: %{}, mobility: %{mode: 1, held: nil, key: true}}
  end

  test "a held sprint key sprints again when combat ends" do
    assert {_info, [{:cast, 80_529}]} =
             Mobility.request(run_held_through_fight(), @out, {:combat, false})
  end
end
