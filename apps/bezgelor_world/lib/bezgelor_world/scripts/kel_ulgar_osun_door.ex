defmodule BezgelorWorld.Scripts.KelUlgarOsunDoor do
  @moduledoc """
  The Osun Door of Kel Ulgar (Wilderrun), on the way to Guardian Pyralos of the raid attunement
  (quest 9478). Player reports: the door does not open.

  The door is Creature2 59905 "Raid Key - Osun Door - MBC": a Simple unit (CreationTypeEnum 10,
  captured as entity type 10 on map prop 5668806), with the generic Activate spell 1817 (one
  Activate effect), 1 s, 1 m, prompt "Unlocking" (text 571089). Its row gives the use nothing
  else: no quest, datacube or prerequisite, no quest animation state and no animation priority, so
  the client never opens it by itself. Its model (display 26926, PRP_Cage_Generic_Rusty_Door_001.m3)
  has AP_State0_Idle (shut), AP_State0_State1 (opening), AP_State1_Idle (open) and AP_State1_State0
  (closing), and the client plays the idle of a unit's StandState (0x14046e720,
  docs/research/2026-10-10-taxis.md). This script opens the door when its own activation succeeds
  (`{:door, :self, :open}`, StandState State1), as `BezgelorWorld.Scripts.GrimveilCageDoors` does.

  Designed (docs/design/designed-values.md, "Kel Ulgar Osun Door"): how long the door stays open is
  our choice (`open_ms/0`, 10 minutes, renewed by every use, as the Grimveil cage doors), then it
  shuts; it opens again the same way. Logs `[OsunDoor]`.
  """
  use BezgelorWorld.Script, creature: [59_905]

  require Logger

  alias BezgelorWorld.Script.Context

  @open_ms 600_000

  @doc "How long the door stays open after it is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, _unit, :activate, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info(
      "[OsunDoor] #{Map.get(player, :name)} opens the Kel Ulgar Osun Door (use #{uses})"
    )

    {[{:door, :self, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use closes the door: an earlier timer finds a newer use and does nothing.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses, do: [{:door, :self, :close}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
