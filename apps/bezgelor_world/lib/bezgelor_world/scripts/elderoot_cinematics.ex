defmodule BezgelorWorld.Scripts.ElderootCinematics do
  @moduledoc """
  Elderoot's story in Everstar Grove (world 990): the step that wakes him and the step that ends him
  each play their cinematic to the player who does it.

    * "Waking Elderoot" (6302): using the Espernetic Interface (Creature2 28080, objective 9675)
      achieves the quest; Elderoot wakes up (`BezgelorWorld.Cinematic.ElderootAwakens`, GC036).
    * "Everything You Ever Wanted to Know" (8784): listening to Elderoot (objective 15740) achieves
      it; the Dominion destroys him (`BezgelorWorld.Cinematic.ElderootBurns`, GC037).

  Each plays when its quest goes from Accepted to Achieved, so a quest completed or reset by other
  means does not replay it. The NexusForever server these cinematics come from credits the step once
  the cinematic has ended instead; here the step is done when the player does it, as for every other
  step, and the cinematic follows.

  Achieving 8784 shows the player the refuge in ruins (`aftermath/0`, the units whose visibility
  prerequisite is 8784 achieved: `BezgelorWorld.Scripts.ElderootRefugeAftermath`). They are kept out
  of that player's view while GC037 plays, as on that server, and come back when the client reports
  it ended, or `hold_ms/0` after it started if it never does: the burning camp is what the cinematic
  ends on, not something to see in its shots.
  """
  use BezgelorWorld.Script, map: 990

  alias BezgelorWorld.Cinematic.{ElderootAwakens, ElderootBurns}

  @accepted 1
  @achieved 2

  # The aftermath (designed_scenery.json): the crown and camp fires, the dead, weeping and fleeing
  # settlers, the attack ships and the scorched Livingroot Keepers.
  @aftermath [
    30_127,
    46_049,
    46_016,
    46_017,
    46_018,
    46_019,
    46_020,
    46_021,
    46_022,
    51_365,
    46_056,
    46_057,
    46_754,
    46_755,
    46_756,
    46_757,
    36_051,
    28_826
  ]

  # GC037's 36.5 s and the 15 s a cinematic is given past its end (`Zone.ScriptHooks`).
  @hold_ms 51_500

  @doc "The cinematic a quest's step plays."
  def cinematic(6302), do: ElderootAwakens
  def cinematic(8784), do: ElderootBurns

  @doc "The Creature2 ids of the refuge in ruins, kept out of view while GC037 plays."
  def aftermath, do: @aftermath

  @doc "How long after GC037 starts the ruins come back if the client never reports its end (ms)."
  def hold_ms, do: @hold_ms

  @impl true
  def on_quest_state_change(%{guid: guid}, 6302, @achieved, @accepted, _ctx),
    do: [{:cinematic, guid, ElderootAwakens}]

  def on_quest_state_change(%{guid: guid}, 8784, @achieved, @accepted, _ctx) do
    Enum.map(@aftermath, &{:hide_from, guid, {:creature_id, &1}}) ++
      [{:cinematic, guid, ElderootBurns}, {:timer, {:ruins, guid}, @hold_ms, guid}]
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, ElderootBurns, _ctx),
    do: show(guid) ++ [{:cancel_timer, {:ruins, guid}}]

  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer({:ruins, guid}, guid, _ctx), do: show(guid)
  def on_timer(_name, _data, _ctx), do: :ok

  defp show(guid), do: Enum.map(@aftermath, &{:show_to, guid, {:creature_id, &1}})
end
