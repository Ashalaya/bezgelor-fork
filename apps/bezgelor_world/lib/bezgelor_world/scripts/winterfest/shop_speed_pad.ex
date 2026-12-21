defmodule BezgelorWorld.Scripts.Winterfest.ShopSpeedPad do
  @moduledoc """
  A speed pad of the Shop Till You Drop station: Creature2 68923, three of them on the shop floor
  (`instances/protostar-supermall.json`). The client's row gives the aura Spell4 80273 "Speed Boost
  Aura" a range of 7 m (`max_range`) and no end (its duration is the client's infinite value), so a
  shopper who stands within 7 m of a pad while the station is open has the aura put on them by the pad,
  and loses it on stepping out of that reach. The Shop takes the aura off everyone when the station
  ends (`ShopTillYouDrop.on_unload/1`).

  The aura carries no speed: its Spell4 rows are an aura and a visual. The speed is the pad's own
  boost, Spell4 78054 "Speed Boost - KLW" (a UnitPropertyModifier of property 100, the move-speed
  multiplier, at 1.5 for 5 s), which the pad puts on a shopper as they come into its reach. That the
  boost is given on entry, and not on each touch within its 1 m range, is a guess (designed-values.md).
  """
  use BezgelorWorld.Script, creature: 68_923, range: 7.0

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
