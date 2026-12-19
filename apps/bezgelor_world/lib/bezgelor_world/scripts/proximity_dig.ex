defmodule BezgelorWorld.Scripts.ProximityDig do
  @moduledoc """
  A dig of a proximity hazard (`BezgelorWorld.Hazard.Proximity`): Wigwalli Treasure's "Dig for
  Treasure!" (Spell4 44479), the one button of the bar the hazard's threshold shows. Its only effect
  is a RavelSignal to retail's server script, which we do not have, so a dig found nothing.

  When the cast completes, a player whose quest step is open and who stands within
  `BezgelorWorld.Hazard.Proximity.dig_range/0` of a live unit of the step's target creature gets one
  of the item the step collects (Item2 27373 "Wigwalli Buried Shiny"), and the step counts it. A dig
  farther away finds nothing. Designed (docs/design/designed-values.md, "Proximity hazards").
  """
  use BezgelorWorld.Script, spell: BezgelorWorld.Hazard.Proximity.dig_spells()

  alias BezgelorWorld.Hazard.Proximity
  alias BezgelorWorld.Script.Context

  @impl true
  def on_cast(player, spell4_id, _targets, ctx) do
    with %{} = hazard <- Proximity.for_dig(spell4_id),
         %{position: at} <- Context.player(ctx, player),
         true <- Proximity.step_open?(hazard, Context.quest_log(ctx, player)),
         item when is_integer(item) <- Proximity.item(hazard),
         targets = for(c <- Context.creatures(ctx, hazard.unit), do: c.position),
         true <- Proximity.dig_found?(targets, at) do
      [
        {:give_item, player, item, 1},
        {:log, :info, "[Hazard] #{player} dug up item #{item} (hazard #{hazard.hazard})"}
      ]
    else
      _ -> :ok
    end
  end
end
