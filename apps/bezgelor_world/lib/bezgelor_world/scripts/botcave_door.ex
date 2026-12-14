defmodule BezgelorWorld.Scripts.BotcaveDoor do
  @moduledoc """
  The Botcave Door in Whitevale (Creature2 20359, "Bot Cave Door - Q5045"), the way up to Equalizer Zyrio (19873)
  in The Dominion Did It (5045). Player report 2482 (GitHub #1880): the door cannot be opened.

  The door is in the captured data as an object spawn of entity type 4 on map prop 968395, and two Door Control
  Panels stand beside it, one on each side: 20366 on the entrance side and 20365 on Zyrio's side. Both carry the
  activate spell 71954 ("Opening Botcave Door"), an Activate and a RavelSignal for retail's script, and are usable
  by every player (prerequisite 1050: IsPlayer). The zone left the door unspawned, so the client kept the map's
  prop shut and the panels had nothing to open. `Zone.Creatures` now spawns the door shut (`@scripted_doors`) and
  this script opens it when either panel is used (`{:door, ..., :open}`).

  Designed (docs/design/designed-values.md, "The Botcave Door"): that the panels open this door is read from the
  unit descriptions and the panels' activation text; how long it stays open is our choice (`open_ms/0`,
  60 seconds, renewed by every use), the time the owner chose for the Explorer Door
  (`BezgelorWorld.Scripts.ExplorerDoor`). Logs `[BotcaveDoor]`.
  """
  use BezgelorWorld.Script, map: [51]

  require Logger

  alias BezgelorWorld.Script.Context

  @panels [20_365, 20_366]
  @door 20_359
  @open_ms 60_000

  @doc "How long the door stays open after a panel is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, %{creature_id: panel}, _kind, ctx) when panel in @panels do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info("[BotcaveDoor] #{Map.get(player, :name)} opens the Botcave Door (use #{uses})")

    {[{:door, {:creature_id, @door}, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # One state for both panels: only the latest use of either closes the door.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses,
      do: [{:door, {:creature_id, @door}, :close}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
