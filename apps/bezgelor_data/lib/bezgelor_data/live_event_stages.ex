defmodule BezgelorData.LiveEventStages do
  @moduledoc """
  The stages of a live event's scripted finale: the units each stage counts and where the ones no
  capture places them stand (`priv/data/designed_live_event_stages.json`).

  A stage names an objective of the event, the units the stage is (Creature2 ids), the line the
  announcer says as it opens (a LocalizedText id), and the spawns of the units the instance
  document lacks. The file follows `bezgelor.live_event_stages.v1`: every event names its world and
  a basis, and every entry carries `provenance` (`reference`, `derived` or `guess`) and a `basis`.

  The SuperMall's Main Event (world 3094, event 679) is the one event with stages today: the Proto
  Turrets stand in the instance document (PR #408), the two Hyper Bots and the Proto-Probe are
  placed here. Read by `BezgelorWorld.PublicEvent.Run` (the stage data the 679 definition's
  `run.main_event` names) and by `BezgelorWorld.Scripts.ProtostarWinterfestMapScript` (the unit
  spawns at the objective that opens the stage).
  """

  alias BezgelorData.{DataDir, Store}

  @file_name "designed_live_event_stages.json"

  @type stage :: %{
          objective: non_neg_integer(),
          label: String.t() | nil,
          line: non_neg_integer() | nil,
          creatures: [non_neg_integer()],
          spawns: [map()],
          provenance: String.t(),
          basis: String.t()
        }

  @type gather :: %{
          objective: non_neg_integer(),
          line: non_neg_integer() | nil,
          provenance: String.t() | nil,
          basis: String.t() | nil
        }

  @type event :: %{
          world_id: non_neg_integer(),
          stages: [stage()],
          gather: gather() | nil,
          provenance: String.t() | nil,
          basis: String.t() | nil
        }

  @doc "Every event's stages, by event id."
  @spec all() :: %{non_neg_integer() => event()}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        data = load()
        :persistent_term.put({__MODULE__, :all}, data)
        data

      data ->
        data
    end
  end

  @doc "The stages of event `id`, or nil."
  @spec get(non_neg_integer()) :: event() | nil
  def get(id), do: Map.get(all(), id)

  @doc "The stages of event `id` (an empty list when the event has none)."
  @spec stages(non_neg_integer()) :: [stage()]
  def stages(id), do: (get(id) || %{stages: []}).stages

  @doc "The stage that counts objective `objective_id` of event `id`, or nil."
  @spec stage(non_neg_integer(), non_neg_integer()) :: stage() | nil
  def stage(id, objective_id), do: Enum.find(stages(id), &(&1.objective == objective_id))

  @doc """
  Every unit placed for event `id`: the instance document's creatures of its world and the units
  this file places, which is what a test checks the event's counted units against.
  """
  @spec creature_ids(non_neg_integer()) :: [non_neg_integer()]
  def creature_ids(id) do
    stages(id)
    |> Enum.flat_map(& &1.creatures)
    |> Kernel.++(placed_creature_ids(id))
  end

  @doc "The Creature2 ids of the units this file places for event `id`."
  @spec placed_creature_ids(non_neg_integer()) :: [non_neg_integer()]
  def placed_creature_ids(id),
    do:
      id
      |> stages()
      |> Enum.flat_map(fn stage -> Enum.map(stage.spawns, & &1.creature_id) end)
      |> Enum.uniq()

  @doc "The units event `id` places itself: its stages' spawns, in the instance document's shape."
  @spec units(non_neg_integer()) :: [map()]
  def units(id), do: id |> stages() |> Enum.flat_map(& &1.spawns)

  @doc """
  Each stage's spawns as the public event's `objective_spawns`: `%{objective id => [spec]}`, where a
  spec is `%{creature_id, count, radius, offset, aggro}` and `offset` is the spawn's place measured
  from the event's anchor (the showroom gather). The stage's units appear when its objective opens,
  so a stage's units are not in the showroom before the one before it is cleared.
  """
  @spec objective_spawns(non_neg_integer(), {float(), float(), float()} | nil) ::
          %{non_neg_integer() => [map()]}
  def objective_spawns(id, anchor) do
    for stage <- stages(id), stage.spawns != [], into: %{} do
      {stage.objective, Enum.map(stage.spawns, &spec(&1, anchor))}
    end
  end

  # A stage spawn as the public event spawns it: its place measured from the anchor.
  defp spec(spawn, anchor) do
    {x, y, z} = spawn.position

    offset =
      if anchor,
        do: {x - elem(anchor, 0), y - elem(anchor, 1), z - elem(anchor, 2)},
        else: {0.0, 0.0, 0.0}

    %{
      creature_id: spawn.creature_id,
      count: 1,
      radius: 10.0,
      offset: offset,
      aggro: true,
      if_missing: false
    }
  end

  @doc "The line the announcer says as the stage counting `objective_id` opens, or nil."
  @spec line(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def line(id, objective_id), do: with(%{line: line} <- stage(id, objective_id), do: line)

  @doc """
  The event's gather, the step whose opening it announces (`gather`): `%{objective, line}`, or nil
  when the event's finale names no gather.
  """
  @spec gather(non_neg_integer()) :: gather() | nil
  def gather(id), do: (get(id) || %{})[:gather]

  @doc "The line the announcer says as the event's gather opens, or nil."
  @spec gather_line(non_neg_integer()) :: non_neg_integer() | nil
  def gather_line(id), do: with(%{line: line} <- gather(id), do: line)

  @doc "The line's English text (the client's LocalizedText), or nil."
  @spec text(non_neg_integer()) :: String.t() | nil
  def text(text_id) when is_integer(text_id) do
    case BezgelorData.get_text(text_id) do
      {:ok, text} -> text
      _ -> nil
    end
  end

  @doc "Read the file again (tests)."
  @spec reload() :: :ok
  def reload do
    :persistent_term.erase({__MODULE__, :all})
    all()
    :ok
  end

  # -- loading ---------------------------------------------------------------------

  defp load do
    path = DataDir.resolve(@file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"events" => events}} <- Jason.decode(body) do
      Map.new(events, fn {id, event} -> {String.to_integer(id), parse_event(event)} end)
    else
      error ->
        require Logger

        Logger.warning("[LiveEventStages] #{@file_name} not read: #{inspect(error)}")
        %{}
    end
  end

  defp parse_event(event) do
    %{
      world_id: event["world_id"],
      provenance: event["provenance"],
      basis: event["basis"],
      gather: parse_gather(event["gather"]),
      stages: Enum.map(event["stages"] || [], &parse_stage/1)
    }
  end

  defp parse_gather(nil), do: nil

  defp parse_gather(gather) do
    %{
      objective: gather["objective"],
      line: gather["line"],
      provenance: gather["provenance"],
      basis: gather["basis"]
    }
  end

  defp parse_stage(stage) do
    %{
      objective: stage["objective"],
      label: stage["label"],
      line: stage["line"],
      creatures: stage["creatures"] || [],
      spawns: Enum.map(stage["spawns"] || [], &parse_spawn/1),
      provenance: stage["provenance"],
      basis: stage["basis"]
    }
  end

  # The unit's own faction (Creature2 factionId), where the file names none.
  defp faction(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{factionId: f}} when is_integer(f) and f > 0 -> f
      _ -> nil
    end
  end

  # A spawn in the instance document's shape, plus the basis of where it stands.
  defp parse_spawn(spawn) do
    creature = spawn["creature_id"]
    {x, y, z} = List.to_tuple(spawn["position"])

    %{
      creature_id: creature,
      position: {x / 1, y / 1, z / 1},
      yaw: (spawn["yaw"] || 0) / 1,
      level: spawn["level"],
      entity_type: spawn["entity_type"],
      display_info: spawn["display_info"] || Store.display_info_for_group(creature, 0.5),
      outfit_info: spawn["outfit_info"] || 0,
      faction1: spawn["faction1"] || faction(creature),
      faction2: spawn["faction2"] || spawn["faction1"] || faction(creature),
      provenance: spawn["provenance"],
      basis: spawn["basis"]
    }
  end
end
