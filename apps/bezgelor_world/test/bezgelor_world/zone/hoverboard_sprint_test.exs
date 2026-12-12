defmodule BezgelorWorld.Zone.HoverboardSprintTest do
  @moduledoc """
  The sprint key on a hoverboard (`Zone.Mobility` with `board?: true`): it is
  remembered for the flame trail and casts nothing. The client takes a board's
  sprint when the ridden UnitVehicle's type is 4 (WildStar64.exe 0x14047be40).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.{BoardTrail, Mobility, Mounts}

  @board %{in_combat?: false, mounted?: true, board?: true, dead?: false}
  @board_fight %{@board | in_combat?: true}

  defp info(mobility), do: %{guid: 7, mobility: mobility, auras: %{}}

  test "the key casts nothing; the trail is wanted while it is held" do
    run = %{mode: Mobility.run(), held: nil}

    assert {held, []} = Mobility.request(info(run), @board, {:sprint, true})
    assert BoardTrail.wanted?(held, false)
    assert {released, []} = Mobility.request(held, @board, {:sprint, false})
    refute BoardTrail.wanted?(released, false)
  end

  test "Sprint mode wants it out of combat only; Run and Walk do not" do
    for {mode, wanted?} <- [{Mobility.sprint(), true}, {Mobility.run(), false}, {Mobility.walk(), false}] do
      assert BoardTrail.wanted?(info(%{mode: mode, held: nil}), false) == wanted?
      refute BoardTrail.wanted?(info(%{mode: mode, held: nil}), true)
    end
  end

  test "entering combat forgets a key pressed before it, not one pressed in it" do
    run = %{mode: Mobility.run(), held: nil}
    {before, []} = Mobility.request(info(run), @board, {:sprint, true})
    {fought, []} = Mobility.request(before, @board_fight, {:combat, true})
    refute BoardTrail.wanted?(fought, true)

    {during, []} = Mobility.request(info(run), @board_fight, {:sprint, true})
    assert BoardTrail.wanted?(during, true)
  end

  test "only a hoverboard, with the switch on, has the trail; its riding spells are as before" do
    before = Application.get_env(:bezgelor_world, :hoverboard_trail)

    on_exit(fn ->
      if before == nil,
        do: Application.delete_env(:bezgelor_world, :hoverboard_trail),
        else: Application.put_env(:bezgelor_world, :hoverboard_trail, before)
    end)

    Application.put_env(:bezgelor_world, :hoverboard_trail, true)
    assert Mounts.trail?(%{vehicle_id: 411})
    refute Mounts.trail?(%{vehicle_id: 0})
    refute Mounts.trail?(nil)
    assert Mounts.riding_spells() == [52_539, 80_530]

    Application.put_env(:bezgelor_world, :hoverboard_trail, false)
    refute Mounts.trail?(%{vehicle_id: 411})
  end
end
