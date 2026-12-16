defmodule BezgelorWorld.Scripts.ColdburrowXenobiteEggs do
  @moduledoc """
  The Xenobite Eggs of Coldburrow Cavern (Creature2 12836, "Xenobite Egg - Northern Wilds - Act II -
  Quest Object"; twelve captured spawns in world 426): the eggs of "Xenobite Egg Smasher" (challenge 107,
  Combat, TargetGroup 1854 = 12836, ChallengeTier 158: ten eggs). A player smashes one by walking over
  it (a community tester, 2026-12-11).

  The egg has no activate spell and nothing in the client tables says how it breaks; a Combat
  challenge counts kills. So a player who comes within `smash_range/0` of a living egg kills it,
  credited to that player (`{:hurt, :self, amount, player}`: the kill path, as a blow would): the
  challenge counts it and starts on it when it is unlocked, and the egg comes back after its spawn's
  respawn time. Designed (docs/design/designed-values.md, "Xenobite Egg Smasher"): the range. Logs
  `[XenobiteEgg]`.
  """
  use BezgelorWorld.Script, creature: [12_836], range: 2.0

  require Logger

  # More than any egg's health: one step breaks it.
  @smash 1_000_000

  @doc "How close a player comes to smash an egg (m)."
  def smash_range, do: 2.0

  @impl true
  def on_enter_range(%{guid: player} = p, _ctx) do
    if Map.get(p, :alive?, true) do
      Logger.debug("[XenobiteEgg] #{player} smashed an egg")
      [{:hurt, :self, @smash, player}]
    else
      :ok
    end
  end
end
