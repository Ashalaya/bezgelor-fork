defmodule BezgelorWorld.Scripts.ExoLab22Door do
  @moduledoc """
  The Dreg Room Door of Crimson Isle's Exo-Lab 22 (world 870, Scarhide Camp; issue 1550: the right
  code on the panel did not open it). The door (Creature2 33410, "Exo-Lab 22 - Dreg Room Door", a
  door unit on map prop 1408750353303) stands between two panels:

    * the keypad outside (33408, "Door Control Panel - CSI", 11.8 m from the door): activate spell
      36565, a ClientSideInteraction keypad (row 407, interactionType 6) whose code is 3734, the code
      in the journal "Dead Men Tell No Tales" (33354, text 295084: "The inner lab is locked ... the
      code is 3734") found by the bones outside; its activate text is "Opening Exo-Lab Door" (295562);
    * the panel inside (33409, "Door Control Panel - No-CSI", 12 m from the door): activate spell
      83162, a 2 s cast and no code, the way out.

  Both spells carry the same RavelSignal (dataBits01 28959), a signal into retail's server scripts
  that no client table resolves. The door was never spawned (`Zone.Creatures` leaves doors out
  unless a script opens them), so the client kept the map's shut prop. `Zone.Creatures` now spawns
  it shut (`@scripted_doors`) and this script opens it when either panel succeeds on a player's use:
  the keypad only after the client answers the right code (`Zone.ClientSideInteractions`), the inner
  panel when its cast completes.

  Designed (docs/design/designed-values.md, "Exo-Lab 22's Dreg Room Door"): that the two panels open
  this door is read from the unit descriptions, the journal and their places (derived); how long it
  stays open is our choice (`open_ms/0`, renewed by every use). The door is one unit for everyone.
  Logs `[ExoLab22]`.
  """
  use BezgelorWorld.Script, map: [870]

  require Logger

  alias BezgelorWorld.Script.Context

  @keypad 33_408
  @inner_panel 33_409
  @door 33_410
  @open_ms 60_000

  @doc "How long the door stays open after a panel was used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  # Only a panel's activate spell succeeding (`:activate`) opens the door: a plain use of the keypad
  # would skip its code.
  def on_activate(player, %{creature_id: panel}, :activate, ctx)
      when panel in [@keypad, @inner_panel] do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info(
      "[ExoLab22] #{Map.get(player, :name)} opens the Dreg Room Door (panel #{panel}, use #{uses})"
    )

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
