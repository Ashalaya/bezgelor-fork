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
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"burrowed_harvest_nodes" => ids}} when is_list(ids) <- Jason.decode(body) do
      ids |> Enum.filter(&is_integer/1) |> MapSet.new()
    else
      _ -> MapSet.new()
    end
  end
end
