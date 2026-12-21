defmodule BezgelorWorld.Scripts.Winterfest.ShopSpeedPad do
  @moduledoc """
  A speed pad of the Shop Till You Drop station: Creature2 68923, three of them on the shop floor
  (`instances/protostar-supermall.json`). The speed is the pad's own boost, Spell4 78054 "Speed Boost -
  KLW": a UnitPropertyModifier of property 100 (the move-speed multiplier) at 1.5 for its 5 s, with a
  `max_range` of 1 m. The pad gives it to a shopper who comes within 1 m of it while the station is open,
  and gives the aura Spell4 80273 "Speed Boost Aura" with it. The aura's rows are an aura and a visual
  (no speed), and its own `max_range` is 7 m; the reach used here is the boost's 1 m, not the aura's 7 m.
  That the pad's reach is the boost's 1 m, and not the 7 m of the aura or the pad's hit radius (about
  0.6 m: a model-less creature at scale 0.6), is a guess (designed-values.md).

  The aura goes when the shopper steps out of the reach, and the Shop takes it off everyone when the
  station ends (`ShopTillYouDrop.on_unload/1`). The boost runs out by itself after 5 s.
  """
  use BezgelorWorld.Script, creature: 68_923, range: 1.0

  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  @count 4601
  @aura 80_273
  @boost 78_054

  @impl true
  def on_enter_range(%{guid: guid}, ctx) do
    if station_open?(ctx), do: [{:apply_aura, guid, @aura}, {:apply_aura, guid, @boost}], else: []
  end

  def on_enter_range(_player, _ctx), do: []

  @impl true
  def on_exit_range(%{guid: guid}, _ctx), do: [{:remove_aura, guid, @aura}]

  def on_exit_range(_player, _ctx), do: []

  # The station is open while its count runs (its gather is done).
  defp station_open?(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{} = objectives} -> match?(%{status: :active}, objectives[@count])
      _ -> false
    end
  end
end
