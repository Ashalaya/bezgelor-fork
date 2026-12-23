defmodule BezgelorWorld.Scripts.HousingModel do
  @moduledoc """
  The Housing Model hologram (Creature2 26350) at the Housing of the Future exhibits, one in Illium and one in Thayd,
  both captured: using it takes a player to their residence (GitHub #1009).

  Its activate spell (Spell4 116, "Activating Housing Model") has only an Activate effect, so what the use does was
  the server's. The client's texts say what: "Use the Housing Model hologram to visit your Sky Plot" (the quests
  9159 and 9160, "Housing of the Future", whose last step, QuestObjective 18081 and 18082, is its use) and "Interact with
  the handy Housing Model to teleport to your new plot of land!" ("Home on the Range", 1177, 6013, 8141, 8142). It
  asks for level 14 (prerequisite 24216), at which a character gets its residence.

  The trip is Recall - House's own, without its cast and cooldown: the residence's entrance, and the exit pad
  leads back to the hologram. A player without a residence stays and is told, and so does one in combat, as at
  the exit pad (`Zone.HousingExit`). The step counts before the trip
  (`Zone.Instance`), and the hologram stays in view after it (`unit?/1`).
  """
  use BezgelorWorld.Script, creature: [26_350], name: "HousingModel"

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.HousingExit

  @doc "Is it the Housing Model? The zone does not hide it as a spent quest unit."
  def unit?(creature_id), do: creature_id == 26_350

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    if Context.in_combat?(ctx, player),
      do: [{:packet, player, ServerChat.system(HousingExit.combat_message())}],
      else: [{:go_home, player}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
