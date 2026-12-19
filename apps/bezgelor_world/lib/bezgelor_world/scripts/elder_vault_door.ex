defmodule BezgelorWorld.Scripts.ElderVaultDoor do
  @moduledoc """
  The Star-Comm Station Door of Levian Bay's Elder Vault ("SURVEILLANCE: Hacking the Grid", Explorer vista 1340).
  Player report 2515: the mission could not be done.

  The door (Creature2 48216, "Star-Comm Station Door - Levian Bay - Act 2 - m1340 - Explorer Vista") is in the
  captured data as an object spawn of entity type 4 on map prop 2675 of the layout STR_Exolab_010 (the client's
  PRP_Door_IrisEldanMicro_000), on the upper floor halfway between the top of the platform's ride (Spline2 14767,
  `Zone.Lifts`) and the vista (WorldLocation2 20055). `Zone.Creatures` spawns it shut (`@scripted_doors`) and this
  script opens it when the Platform Control Panel (48259) is used, the panel that also sends the platform up.

  Designed (docs/design/designed-values.md, "Lifts: the Elder Vault's platform"): nothing in the data says what
  opened the door; the panel's activate spell (Spell4 46659) is an Activate, SetBusy rows and a RavelSignal at 34 s
  for retail's script. That the panel opens it follows the Explorer Door and the Botcave door; how long it stays
  open is their chosen time (`open_ms/0`, 60 seconds, renewed by every use). Logs `[ElderVaultDoor]`.
  """
  use BezgelorWorld.Script, map: [1387]

  require Logger

  alias BezgelorWorld.Script.Context

  @panel 48_259
  @door 48_216
  @open_ms 60_000

  @doc "How long the door stays open after the panel is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, %{creature_id: @panel}, _kind, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info(
      "[ElderVaultDoor] #{Map.get(player, :name)} opens the Star-Comm Station Door (use #{uses})"
    )

    {[{:door, {:creature_id, @door}, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use shuts the door.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses,
      do: [{:door, {:creature_id, @door}, :close}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
