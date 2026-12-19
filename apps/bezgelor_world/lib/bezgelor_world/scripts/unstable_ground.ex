defmodule BezgelorWorld.Scripts.UnstableGround do
  @moduledoc """
  The Unstable Ground of Flamedancer Enclave (Malgrave), the way into Exo-Lab XC42 for "A Great
  Discovery" (Dominion 8551, Exile 7375). Player report 2061: "the cracked floor does not break".

  The floor is in the captured data as an object spawn of entity type 4 (Creature2 36236 "Unstable
  Ground", CreationTypeEnum 4 Door, ActivePropId 1966618) on the step's marker (WorldLocation2 28512).
  Its activate spell is 64956, "Opening Sinkhole Door" (2 s cast, 5 m, Activate and SetBusy), and the
  client offers it only with 7375 or 8551 accepted, achieved or completed (prerequisiteIdAnimState
  16933). The zone loader skipped every door, so the client kept its own unbroken prop and there was
  nothing to use. `Zone.Creatures` now spawns it shut (`@scripted_doors`), and this script opens it
  when its own activation succeeds (StandState State1, as `Scripts.GrimveilCageDoors`). The same use
  completes the step, EnterZone 1978, in place (`ObjectiveRules`, `@designed_credit_units`): the lab,
  world 1833, has no content on this server, so the player stays in Malgrave.

  Designed (docs/design/designed-values.md, "Unstable Ground"): the floor stays open `open_ms/0`
  (30 s, renewed by every use), then closes, so that nobody else walks into an open sinkhole long after.
  Logs `[UnstableGround]`.
  """
  use BezgelorWorld.Script, creature: [36_236]

  require Logger

  alias BezgelorWorld.Script.Context

  @open_ms 30_000

  @doc "How long the floor stays open after it is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, _unit, :activate, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info("[UnstableGround] #{Map.get(player, :name)} breaks the floor (use #{uses})")

    {[{:door, :self, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use closes the floor: an earlier timer finds a newer use and does nothing.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses, do: [{:door, :self, :close}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
