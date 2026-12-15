defmodule BezgelorData.BurrowedNodes do
  @moduledoc """
  Mining and relic nodes that sit dug into the ground, per Creature2 id, from
  `priv/data/burrowed_harvest_nodes.json`.

  Every ore node model (`Art/Prop/Natural/Tradeskill/MiningNode/*/MiningNode_*.m3`), every
  relic node model (`Art/Creature/Harvesting_Relic/Relic_Critter/Relic_Critter_*.m3`) and the
  bare `MiningHorde.m3` share one skeleton: a stone on the back of a crab. Their
  Default_Stand (150) stands the crab on its legs, from the ground to 3 m up. Their
  Default_Cast_Burrow_Loop (822) holds it dug in, from 1.3 m under the ground to 1.9 m up:
  only the stone shows, as on retail. Hits in that pose play Default_Burrow_Wound (6644 and
  its four directions). The listed creatures are the harvest nodes whose every display uses
  one of those models; the "Active" relic nodes (`*_Special.m3`, Default_Stand only) and the
  Ore Wurms are not among them.

  A listed node is created in StandState 7 and then sent Emotes 80 (StandState 7 with
  `modelSequenceIdStandState` 822), the loop the client holds (`pose/1`). Read once.

  ## Stone stages

  Each model's displays (Creature2DisplayInfo) are the same stone in steps: an ore node's
  four displays show ever smaller stones (meshes 86, 87, 88, 89; Iron 2.83, 2.78, 2.48 and
  2.18 m high), a relic node's four drop one piece after another (86-89, then three, two,
  one). A node starts at its own display (a "Disguise" node further down the list) and
  steps down as it is hit (`stage_display/3`): to stage 1 at a third of its health lost,
  stage 2 at two thirds and stage 3 at 80 %. The shares are measured on retail: an Iron
  Node (2,360 to 2,754 health) changed after 968, 1,767 and 2,360 damage and went at
  2,754; a smaller one changed once, after 831 of 832 to 1,242. `node_stages` in the file
  lists, per node, the stages still ahead of it as `[stage, display]`.
  """

  @file_name "burrowed_harvest_nodes.json"

  # Emotes 80: ChangesStandState, StandState 7, modelSequenceIdStandState 822 (Default_Cast_Burrow_Loop).
  @stand_state 7
  @emote 80

  @doc "`{stand_state, emote_id}` a node is held in, or nil for a creature that is not a burrowed node."
  @spec pose(non_neg_integer() | nil) :: {7, 80} | nil
  def pose(creature_id) do
    if burrowed?(creature_id), do: {@stand_state, @emote}
  end

  @doc "Is the Creature2 id a node that sits dug in?"
  @spec burrowed?(non_neg_integer() | nil) :: boolean()
  def burrowed?(creature_id) when is_integer(creature_id), do: MapSet.member?(all(), creature_id)
  def burrowed?(_creature_id), do: false

  @doc "Every listed Creature2 id."
  @spec all() :: MapSet.t(non_neg_integer())
  def all, do: data().ids

  # Health lost (a share of the maximum) from which a stage shows.
  @stage_damage %{1 => 1 / 3, 2 => 2 / 3, 3 => 0.8}

  @doc "The stone stages still ahead of a node, `[{stage, display_info}]` in order (empty for none)."
  @spec stages(non_neg_integer() | nil) :: [{1..3, non_neg_integer()}]
  def stages(creature_id), do: Map.get(data().stages, creature_id, [])

  @doc """
  The stage a node of `max_health` starts at: a smaller stone for fewer health steps
  (`BezgelorData.NodeHealthSteps.multiple/2`). The most steps a node can have (ore 4, relic
  5) is one more than its stages; a node of that many shows its whole stone (0), each step
  fewer starts one stage smaller (an Iron Node of 3,080: 0, 2,310: 1, 1,540: 2). 0 when its
  steps are unknown. Designed: retail nodes of one kind came in sizes that gave fewer
  chunks for a smaller stone (a community tester's reading); which display each size had is
  not captured.
  """
  @spec start_stage(non_neg_integer() | nil, number() | nil) :: non_neg_integer()
  def start_stage(creature_id, max_health) do
    n = length(stages(creature_id))

    case BezgelorData.NodeHealthSteps.multiple(creature_id, max_health) do
      steps when is_integer(steps) and n > 0 -> min(max(n + 1 - steps, 0), n)
      _ -> 0
    end
  end

  @doc """
  The display a node at `health` of `max_health` shows: the stage it starts at
  (`start_stage/2`) or the last stage whose share of lost health is reached, whichever is
  smaller, or nil while it still shows its own.
  """
  @spec stage_display(non_neg_integer() | nil, number(), number()) :: non_neg_integer() | nil
  def stage_display(creature_id, health, max_health)
      when is_number(health) and is_number(max_health) and max_health > 0 do
    lost = 1 - health / max_health
    start = start_stage(creature_id, max_health)

    creature_id
    |> stages()
    |> Enum.filter(fn {stage, _display} -> stage <= start or lost >= Map.fetch!(@stage_damage, stage) end)
    |> List.last()
    |> case do
      {_stage, display} -> display
      nil -> nil
    end
  end

  def stage_display(_creature_id, _health, _max_health), do: nil

  @doc """
  The display of the stone stage after the one a node of `max_health` starts at
  (`start_stage/2`), or nil when it has none left.
  """
  @spec next_display(non_neg_integer() | nil, number() | nil) :: non_neg_integer() | nil
  def next_display(creature_id, max_health \\ nil) do
    start = start_stage(creature_id, max_health)

    case Enum.drop_while(stages(creature_id), fn {stage, _display} -> stage <= start end) do
      [{_stage, display} | _] -> display
      [] -> nil
    end
  end

  defp data do
    case :persistent_term.get({__MODULE__, :data}, nil) do
      nil ->
        data = load()
        :persistent_term.put({__MODULE__, :data}, data)
        data

      data ->
        data
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"burrowed_harvest_nodes" => ids} = json} when is_list(ids) <- Jason.decode(body) do
      %{
        ids: ids |> Enum.filter(&is_integer/1) |> MapSet.new(),
        stages: json |> Map.get("node_stages", %{}) |> Map.new(&stages_entry/1)
      }
    else
      _ -> %{ids: MapSet.new(), stages: %{}}
    end
  end

  defp stages_entry({id, list}),
    do: {String.to_integer(id), for([stage, display] <- list, do: {stage, display})}
end
