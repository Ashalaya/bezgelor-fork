defmodule BezgelorWorld.Scripts.LoyalSubject do
  @moduledoc """
  "A Loyal Subject" (8109, Dominion, Augment Facility X426 in Whitevale): the Eldan Prison that holds Scientist
  Bizi opens when the last step, "Deactivate the Prison Force Field Controls" (objective 14655, Creature2 27361),
  is done. Report 1767: the step completed and the forcefield stayed up.

  What the client tables give (derived):

    * the prison is Creature2 26934 "Eldan Prison - Q5932" (a captured spawn on map prop 1175533, beside Bizi).
      The client draws it open (ModelSequence 1122) under the first of its animation priorities that holds, and
      shut (1118) otherwise: 9338 UnderSpell(32297 "Q5932 Vis Check"), 32874 QuestState(5932) Achieved or
      Completed, 33705 InTriggerVolume (a type the client always fails). The player is the primary unit of that
      check (WildStar64.exe 1.7.8.16042 0x14046c700 passes the local player and the prison; case 0xf of
      0x1404a2100 reads the primary unit's auras). So the Exile of 5932 sees it open by quest state; no priority
      names 8109, and a Dominion sees it open only under 32297.
    * the controls serve both quests (Prerequisite 16016: 5932 objective 4 or 8109 objective 2 active). Their
      activate spell 42287 "Q5932/8109" sends a RavelSignal per faction to retail's server script (9595 under
      Prerequisite 19, Exile; 13654 under 18, Dominion), and nothing in the client data puts a player under 32297.
      32297 has the shape of the other quest tags the server gives (a Fluff with flags 2 and no duration, as
      Q5646_InfiniteTag 30972, `BezgelorWorld.Quest.TagAuras`).

  Ours (docs/design/designed-values.md, "A Loyal Subject's prison"): when the step is done the player casts
  32297 on itself, so its client draws the prison open. That retail's script for signal 13654 did this is our
  reading. Status: designed; not yet seen in a client.
  """
  use BezgelorWorld.Script, quest: 8109

  @quest 8109
  # Objective 14655, "Deactivate the Prison Force Field Controls".
  @controls_index 2
  @vis_check 32_297

  @impl true
  def on_objective_update(%{guid: guid}, @quest, @controls_index, progress, _ctx)
      when is_integer(progress) and progress >= 1,
      do: [{:apply_aura, guid, @vis_check}]

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok
end
