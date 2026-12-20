defmodule BezgelorWorld.Scripts.CreativeMarketing do
  @moduledoc """
  Creative Marketing (Quest2 5835, Whitevale, Prosperity Junction; GitHub #1792): "Use the Protostar
  B.L.I.M.P. in Prosperity Junction to airdrop promotional plushies" (QuestObjective 8930, 22). Its `data`
  is Spell4 31757 "Q5835 - Plushie Cannon", the one button of ActionBarShortcutSet 249, aimed at the ground
  up to 100 m off with a 15 m circle; its only effect is a RavelSignal to retail's server script.

  The rider boards the blimp (Creature2 26359, a Taxi), which flies Spline2 7341 over Augment Facility X426
  and back (`BezgelorWorld.VehicleRoutes`) with that bar shown (`Zone.Mounts.vehicle_bar/1`). Each living
  Ascendancy unit a drop lands on (TargetGroup 2329, the spell's AoE group) counts one. Boarding counts
  nothing, so the step is this script's alone. Designed (docs/design/designed-values.md, "Creative
  Marketing: the blimp's plushie cannon").
  """
  use BezgelorWorld.Script, spell: 31_757, objectives: [8930]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.AoeTargets

  @quest 5835
  @objective 8930
  @accepted 1
  @blimp 26_359
  @cannon 31_757

  @impl true
  def on_cast(player, @cannon, targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         @blimp <- Context.riding(ctx, player),
         hit when hit > 0 <- ascendancy(ctx, targets) do
      [{:advance_objective, player, @objective, hit}]
    else
      _ -> :ok
    end
  end

  defp ascendancy(ctx, targets) do
    factions = AoeTargets.aoe_factions(@cannon)

    units = targets |> Enum.uniq() |> Enum.map(&Context.creature(ctx, &1))
    Enum.count(units, &(&1 != nil and &1.alive? and &1.faction in factions))
  end
end
