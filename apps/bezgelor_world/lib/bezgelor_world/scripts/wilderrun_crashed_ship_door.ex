defmodule BezgelorWorld.Scripts.WilderrunCrashedShipDoor do
  @moduledoc """
  The crashed ship in Wilderrun's Torine Hunting Grounds (GitHub #922, player report 3253: "a door control
  panel inside a tree house that does nothing when used").

  The captured data has the ship's door, "Crashed Ship Door" (Creature2 30039, "Crashed Ship Power Door -
  Wilderrun - T1 - Crashed Ship - Door", entity type 4 on map prop 1238263), and 7.6 m from it the "Door
  Control Panel" (30041, "Ship Control Panel - Wilderrun - T1 - Crashed Ship - Door Panel", map prop 1238845).
  The panel's activate spell (34386, "Activating Control Panel - Wilderrun - T1 - Found Content") is an
  Activate and a RavelSignal for retail's script, with no prerequisite. The zone left the door unspawned, so
  the client kept the map's prop shut and the panel had nothing to open. `Zone.Creatures` now spawns the door
  shut (`@scripted_doors`) and this script opens it when the panel is used (`{:door, ..., :open}`).

  Designed (docs/design/designed-values.md, "The Wilderrun crashed ship door"): that the panel opens this door
  is read from the two units' descriptions and their place; it shuts 60 seconds after the last use, the time
  of the Botcave Door (`BezgelorWorld.Scripts.BotcaveDoor`). Logs `[WilderrunCrashedShipDoor]`.
  """
  use BezgelorWorld.Script, map: [22]

  require Logger

  alias BezgelorWorld.Script.Context

  @panel 30_041
  @door 30_039
  @open_ms 60_000

  @doc "How long the door stays open after the panel is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, %{creature_id: @panel}, _kind, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info("[WilderrunCrashedShipDoor] #{Map.get(player, :name)} opens the crashed ship's door (use #{uses})")

    {[{:door, {:creature_id, @door}, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use closes the door.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses,
      do: [{:door, {:creature_id, @door}, :close}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
