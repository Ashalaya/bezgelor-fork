defmodule BezgelorWorld.Scripts.NooksWarmBrew do
  @moduledoc """
  Nooks' Warm Brew (Creature2 51019, "Northern Wilds - 1 - Q8961 Flavor Buff"; captured by the
  wreckage fire of the Northern Wilds, world 426): the pot Nooks Barkbiter leaves once "Wreckage
  Refuge" (8961) is done. Drinking it (its activate spell 1817) gives "Feeling Warm" (Spell4 50277,
  "You now run slightly faster, thanks to the brew Nooks placed by the wreckage fire").

  The client offers the pot by its `prerequisiteIdAnimState` 20943: 8961 completed and the player
  not under 50277. Nothing in the client data applies the buff: it was the retail server's, and a
  walkthrough video of the zone's quests says completing 8961 unlocks the brew, "a run speed bonus".
  So the buff is given when the activation succeeds, to a player who completed 8961 (a client that
  offers the pot to anyone else gets nothing); a new drink replaces the buff.
  """
  use BezgelorWorld.Script, creature: [51_019]

  alias BezgelorWorld.Script.Context

  @wreckage_refuge 8961
  @completed 3
  @feeling_warm 50_277

  @doc "The buff the brew gives: Spell4 50277, Feeling Warm."
  def buff, do: @feeling_warm

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:activate, :plain] do
    if Context.quest_state(ctx, player, @wreckage_refuge) == @completed,
      do: [{:remove_aura, player, @feeling_warm}, {:apply_aura, player, @feeling_warm}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
