defmodule BezgelorWorld.Scripts.Winterfest.FerrisNet do
  @moduledoc """
  The Festive Catcher's net (SuperMall in the Sky, Ferris Wheel Heights, public event 679).

  Retail (the recordings of the Ferris Wheel Heights): "a slank in it lies in a yellow net, shows 'Disable',
  and counts". The client's rows: the catcher is Spell4 77191 ("Festive Slank PO4478 - Throw", 20 m, cooldown
  4 s) and its only effect is a Proxy to 77192, whose rows are a RavelSignal (the credit, retail's script),
  SetBusy, Fluff and a CCStateSet of state 12. "Disable" is that crowd control's name ("Disable: Prevents any
  action", text 553071), not an activate text: nothing is pressed on a netted slank.

  The credit is the event's own (`abilities` of event 679, `once_per_unit`). The net is this script's: the
  slanks are neutral to the player (faction 988, level 5 with the players' factions), so the proxy's CCStateSet,
  which only lands on a foe, would not hold one. Each slank the cast reached casts 77192 on itself, which
  lands its own rows (the net's visual, SetBusy, the Disable until removed) on it; the creatures' patrol stands
  still under it. `BezgelorWorld.Scripts.Winterfest.FerrisSlanks` takes the nets off when the station ends.

  Ours (retail shows only that a netted slank lies and counts): a netted slank stays netted until the
  station ends (`docs/design/designed-values.md`).
  """
  use BezgelorWorld.Script, spell: 77_191

  alias BezgelorWorld.Script.Context

  @net 77_192
  # Festive Slank, Mall Slank, Nest Slank.
  @slanks [68_121, 68_123, 72_562]

  @doc "The spell a netted slank is under."
  def net, do: @net

  @impl true
  def on_cast(_player, _spell, targets, ctx) do
    for guid <- targets,
        %{creature_id: id} = unit <- [Context.creature(ctx, guid)],
        id in @slanks and unit.alive?,
        do: {:apply_aura, guid, @net}
  end
end
