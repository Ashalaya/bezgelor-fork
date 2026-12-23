defmodule BezgelorWorld.Scripts.BlademothersRefuge do
  @moduledoc """
  "Blademother's Refuge" (Quest2 6371, Wilderrun, both factions; GitHub #3053), what goes on before and after its
  trial. The trial itself is a quest holdout (`BezgelorWorld.Scripts.QuestHoldouts`).

  Deathbringer Sybil (58572) answers who speaks with her (objective 14703): "Those who would seek the Blademother's
  blessing: prove you are worthy in the eyes of Vitara!" (text 551325), over her head and in the chat, as a retail
  recording has it (https://www.youtube.com/watch?v=KmENzJVhUa0&t=2764, 46:04). No table of the client names the text.

  Handing it in to Tresayne Toria plays her introduction (`BezgelorWorld.Cinematic.TresayneIntro`, GC083) to that
  player, as in the recording (49:11). The quest is completed and its reward given before, so whoever closes the scene
  or leaves the game while it plays loses nothing, and it does not play again when they come back.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Cinematic.TresayneIntro

  @quest 6371
  @achieved 2
  @completed 3
  @talk_step 0
  @sybil 58_572
  @answer 551_325

  @impl true
  def on_objective_update(_player, @quest, @talk_step, progress, _ctx) when progress >= 1,
    do: [{:say, {:creature_id, @sybil}, {:text_id, @answer}}]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, @completed, @achieved, _ctx),
    do: [{:cinematic, guid, TresayneIntro}]

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok
end
