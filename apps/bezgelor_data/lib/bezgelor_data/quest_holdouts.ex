defmodule BezgelorData.QuestHoldouts do
  @moduledoc """
  Quest steps that are a holdout: a QuestObjective of type 25 (CompleteEvent) whose `data` is a PathSoldierEvent, the
  wave defence the Soldier path's holdouts use, at the step's marker. "Defend the Gate" (4954, objective 7260) names
  event 85 and "Ravenous Dusk" (6900, 12928) event 334.

  That `data` is a PathSoldierEvent and not a PublicEvent rests on the client's tables and on recordings: of the 141
  events the type 25 steps name, 138 are PathSoldierEvent rows (467, 471 and 474 are not) and 97 are PublicEvent rows;
  the attackers' Creature2 rows are described "Q4954 Holdout", "Q6900 Holdout"; and the recordings show those events'
  waves and times in the holdout window.

  From the client: the event's kind and times (PathSoldierEvent), the world and the place (the objective's first
  marker, a WorldLocation2). From `priv/data/designed_quest_holdouts.json`, per step, with its provenance: what starts
  it, the attackers of each wave, the pause after a wave is dead, the ring on the ground and the lines said. A
  quest without a record here keeps what it had (`BezgelorWorld.Quest.ObjectiveRules.event_stand_in?/1`).

  `BezgelorWorld.Scripts.QuestHoldouts` starts them, `BezgelorWorld.Scripts.PathHoldout` runs them.
  """

  alias BezgelorData.Store

  @file_name "designed_quest_holdouts.json"

  @typedoc """
  A holdout's plan, in the shape of a Soldier holdout's (`BezgelorData.Paths.holdout/1`) with what a quest adds.
  `start` is `:accept` (the quest accepted) or `{:use, creature2_id}` (the unit used).
  """
  @type t :: %{
          objective_id: pos_integer(),
          quest_id: pos_integer(),
          name: String.t(),
          event: pos_integer(),
          type: non_neg_integer(),
          initial_spawn_time: non_neg_integer(),
          max_time_between_waves: non_neg_integer(),
          max_event_time: non_neg_integer(),
          world: pos_integer(),
          position: {float(), float(), float()},
          start: :accept | {:use, pos_integer()},
          ring: pos_integer() | nil,
          clear_pause_ms: non_neg_integer(),
          waves: [
            %{wave: non_neg_integer(), boss: boolean(), spawns: [{pos_integer(), pos_integer()}]}
          ],
          defend: [],
          lines: [%{creature_id: pos_integer(), text_id: pos_integer(), at_ms: non_neg_integer()}],
          provenance: String.t(),
          basis: String.t()
        }

  @doc "Every quest holdout, by objective id."
  @spec all() :: [t()]
  def all, do: index().all

  @doc "The holdout of a QuestObjective, or nil."
  @spec get(term()) :: t() | nil
  def get(objective_id), do: Map.get(index().by_objective, objective_id)

  @doc "Is this QuestObjective a holdout the server runs?"
  @spec holdout?(term()) :: boolean()
  def holdout?(objective_id), do: Map.has_key?(index().by_objective, objective_id)

  @doc "The holdouts in a world."
  @spec in_world(non_neg_integer()) :: [t()]
  def in_world(world_id), do: for(h <- all(), h.world == world_id, do: h)

  @doc "Every creature a quest holdout sends at the player."
  @spec attackers() :: MapSet.t(pos_integer())
  def attackers,
    do:
      for(
        h <- all(),
        %{spawns: spawns} <- h.waves,
        {creature, _n} <- spawns,
        into: MapSet.new(),
        do: creature
      )

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        all = load()
        index = %{all: all, by_objective: Map.new(all, &{&1.objective_id, &1})}
        # (nothing is kept while the client's tables are not loaded)
        if all != [], do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"holdouts" => records}} <- Jason.decode(body) do
      records |> Enum.map(&holdout/1) |> Enum.reject(&is_nil/1) |> Enum.sort_by(& &1.objective_id)
    else
      _ -> []
    end
  end

  # nil when the client's tables lack the step, its event or its marker.
  defp holdout(%{"objective_id" => objective_id} = r) do
    with {:ok, objective} <- Store.get(:quest_objectives, objective_id),
         {:ok, event} <- Store.get(:path_soldier_events, objective.data),
         {:ok, place} <- Store.get_world_location(objective.worldLocationsIdIndicator00) do
      %{
        objective_id: objective_id,
        quest_id: r["quest_id"],
        name: r["name"],
        event: objective.data,
        type: event.pathSoldierEventType,
        initial_spawn_time: event.initialSpawnTime,
        max_time_between_waves: event.maxTimeBetweenWaves,
        max_event_time: event.maxEventTime,
        world: place.worldId,
        position: {place.position0 / 1, place.position1 / 1, place.position2 / 1},
        start: start(r["start"]),
        ring: r["ring"],
        clear_pause_ms: r["clear_pause_ms"],
        waves:
          for {spawns, i} <- Enum.with_index(r["waves"]) do
            %{
              wave: i,
              boss: false,
              spawns: for([creature, count] <- spawns, do: {creature, count})
            }
          end,
        defend: [],
        lines:
          for(
            l <- r["lines"] || [],
            do: %{creature_id: l["creature_id"], text_id: l["text_id"], at_ms: l["at_ms"]}
          ),
        provenance: r["provenance"],
        basis: r["basis"]
      }
    else
      _ -> nil
    end
  end

  defp start(%{"on" => "accept"}), do: :accept
  defp start(%{"on" => "use", "creature_id" => creature_id}), do: {:use, creature_id}
end
