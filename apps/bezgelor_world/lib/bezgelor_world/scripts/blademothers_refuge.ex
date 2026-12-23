defmodule BezgelorWorld.Scripts.BlademothersRefuge do
  @moduledoc """
  "Blademother's Refuge" (Quest2 6371, Wilderrun, both factions; GitHub #3053), what goes on before its
  trial. The trial itself is a quest holdout (`BezgelorWorld.Scripts.QuestHoldouts`).

  Deathbringer Sybil (58572) answers who speaks with her (objective 14703): "Those who would seek the Blademother's
  blessing: prove you are worthy in the eyes of Vitara!" (text 551325), over her head and in the chat, as a retail
  recording has it (https://www.youtube.com/watch?v=KmENzJVhUa0&t=2764, 46:04). No table of the client names the text.
  """
  use BezgelorWorld.Script, map: 22

  @quest 6371
  @talk_step 0
  @sybil 58_572
  @answer 551_325

  @impl true
  def on_objective_update(_player, @quest, @talk_step, progress, _ctx) when progress >= 1,
    do: [{:say, {:creature_id, @sybil}, {:text_id, @answer}}]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok
end
