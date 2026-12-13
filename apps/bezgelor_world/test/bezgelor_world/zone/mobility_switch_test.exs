defmodule BezgelorWorld.Zone.MobilitySwitchTest do
  @moduledoc """
  The `sprint_resume_after_combat` switch (`BezgelorWorld.Zone.Mobility`): a sprint
  key still held when combat ends sprints again while it is on (the default), and
  not while it is off, which is the behaviour before the switch. Not async: it sets
  the application environment, which the async Mobility tests do not read.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.Mobility

  @out %{in_combat?: false, mounted?: false, dead?: false}

  setup do
    previous = Application.fetch_env(:bezgelor_world, :sprint_resume_after_combat)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :sprint_resume_after_combat, value)
        :error -> Application.delete_env(:bezgelor_world, :sprint_resume_after_combat)
      end
    end)

    :ok
  end

  defp run_held_through_fight do
    %{guid: 7, auras: %{}, mobility: %{mode: 1, held: nil, key: true}}
  end

  test "on by default: a held sprint key sprints again when combat ends" do
    Application.delete_env(:bezgelor_world, :sprint_resume_after_combat)

    assert {_info, [{:cast, 80_529}]} =
             Mobility.request(run_held_through_fight(), @out, {:combat, false})
  end

  test "off: a held sprint key does not sprint when combat ends, as before the switch" do
    Application.put_env(:bezgelor_world, :sprint_resume_after_combat, false)
    assert {_info, []} = Mobility.request(run_held_through_fight(), @out, {:combat, false})
  end
end
