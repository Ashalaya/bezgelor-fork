defmodule BezgelorWorld.Spell.PsiChargeTest do
  @moduledoc """
  The tier 8 Psi Charge of Telekinetic Strike and Psychic Frenzy grants its Psi Point
  (report 862).

  Client data: the tier 8 rows (52358, 55381) each give a stack of Psi Charge (51964, 8 s) and
  put the Proc 51963 on the caster. Tooltip text 507478: "Grant yourself a Psi Charge stack, at
  3 stacks gain an additional Psi Point." The Proc (effect 122737: trigger 27, holder condition
  22150, three stacks of 51964) casts 51966, which gives the point and removes both auras. The
  server fired no proc of trigger 27, so the stacks stood at 3 and gave nothing.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @telekinetic_strike_t8 52_358
  @telekinetic_strike 32_893
  @psychic_frenzy_t8 55_381
  @psi_charge 51_964
  @psi_charge_proc 51_963
  @psi_points 6

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 3, level: 50, report: false)

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 1_000_000, level: 50)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp auras(ctx),
    do: zone_state(ctx.zone).player_info[ctx.player] |> Map.get(:auras, %{}) |> Map.values()

  defp stacks(ctx) do
    auras(ctx)
    |> Enum.filter(&(&1.spell4_id == @psi_charge))
    |> Enum.map(& &1.stacks)
    |> Enum.max(fn -> 0 end)
  end

  defp psi(ctx),
    do: zone_state(ctx.zone).player_info[ctx.player].vitals |> Map.get(@psi_points, 0.0)

  # Press, then wait for the cast, its hit and what follows from it.
  defp press(ctx, spell4, n) do
    cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, n)
    Process.sleep(2_200)
  end

  test "the third Telekinetic Strike spends the three charges for one more Psi Point", ctx do
    press(ctx, @telekinetic_strike_t8, 1)
    assert {psi(ctx), stacks(ctx)} == {1.0, 1}
    press(ctx, @telekinetic_strike_t8, 2)
    assert {psi(ctx), stacks(ctx)} == {2.0, 2}
    press(ctx, @telekinetic_strike_t8, 3)
    assert {psi(ctx), stacks(ctx)} == {4.0, 0}
    refute Enum.any?(auras(ctx), &(&1.spell4_id == @psi_charge_proc))

    # The next one starts again at one charge.
    press(ctx, @telekinetic_strike_t8, 4)
    assert {psi(ctx), stacks(ctx)} == {5.0, 1}
  end

  test "Psychic Frenzy's charge counts with Telekinetic Strike's", ctx do
    press(ctx, @telekinetic_strike_t8, 1)
    press(ctx, @telekinetic_strike_t8, 2)
    before = psi(ctx)
    assert stacks(ctx) == 2
    press(ctx, @psychic_frenzy_t8, 3)
    assert stacks(ctx) == 0
    # The charge's point, whatever Frenzy's own hit builds.
    assert psi(ctx) >= before + 1.0
  end

  test "only Psychic Frenzy's first press gives a charge", ctx do
    for n <- 1..3, do: press(ctx, @psychic_frenzy_t8, n)
    assert stacks(ctx) == 1
  end

  test "below tier 8 there is no charge", ctx do
    press(ctx, @telekinetic_strike, 1)
    press(ctx, @telekinetic_strike, 2)
    press(ctx, @telekinetic_strike, 3)
    assert {psi(ctx), stacks(ctx)} == {3.0, 0}
  end

  test "the switch: psi_charge_point off leaves the three stacks standing", ctx do
    Application.put_env(:bezgelor_world, :psi_charge_point, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :psi_charge_point) end)

    for n <- 1..3, do: press(ctx, @telekinetic_strike_t8, n)
    assert {psi(ctx), stacks(ctx)} == {3.0, 3}
  end

  test "the full resource still gives nothing past five", ctx do
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 5)
    for n <- 1..3, do: press(ctx, @telekinetic_strike_t8, n)
    assert {psi(ctx), stacks(ctx)} == {5.0, 0}
  end
end
