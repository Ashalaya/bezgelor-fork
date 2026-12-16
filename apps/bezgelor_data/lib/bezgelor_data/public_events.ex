defmodule BezgelorData.PublicEvents do
  @moduledoc """
  Public event templates from the client tables (NexusForever
  `PublicEventTemplate`): a PublicEvent.tbl row with its PublicEventObjective
  rows, the teams those objectives name (PublicEventTeam) and its custom stats
  (PublicEventCustomStat, ordered by `statIndex`). Templates are built once per
  event and cached in `persistent_term`.

  Enums (NexusForever `NexusForever.Game.Static.PublicEvent`):

    * objective type (`publicEventObjectiveTypeEnum`): see `objective_type/1`
    * category: 0 Main, 1 Optional, 2 PlayerPath, 3 Challenge
    * flags: 0x01 InitialObjective (active when the event starts), 0x80
      dynamic max (NF `Unknown80`: the objective completes at its dynamic max,
      not `count`); the others are display flags the client reads
    * team: 1 PublicTeam, 2 Red, 3 Blue, 4 Exiles, 5 Dominion, ...
    * event type (`publicEventTypeEnum`): 0 WorldEvent, 1 Dungeon, 11
      SubEvent, 21 NonCombatEvent, ...
  """

  alias BezgelorData.Store

  @objective_types %{
    0 => :kill_target_group,
    1 => :kill_event_unit,
    2 => :collect_item,
    3 => :activate_target_group,
    4 => :activate_target_group_checklist,
    5 => :script,
    6 => :participants_in_trigger_volume,
    7 => :interact_depot,
    8 => :kill_event_objective_unit,
    9 => :script_without_count,
    10 => :kill_other_team,
    11 => :control_point_defend,
    12 => :defend_objective_unit,
    13 => :timed_win,
    14 => :kill_cluster_target_group,
    15 => :kill_cluster_event_unit,
    16 => :kill_cluster_event_objective_unit,
    17 => :talk_to,
    18 => :talk_to_checklist,
    19 => :turnstile,
    20 => :exterminate,
    21 => :resource_pool,
    22 => :virtual_collect,
    23 => :contested_area,
    24 => :state,
    25 => :script_without_max,
    26 => :gather_resource,
    27 => :capture_point_defend,
    30 => :capture_point,
    31 => :bomb_deployment,
    32 => :victory_pool,
    34 => :hard_mode
  }

  @categories %{0 => :main, 1 => :optional, 2 => :player_path, 3 => :challenge}

  @flag_initial 0x01
  @flag_dynamic_max 0x80

  @type objective :: %{
          id: non_neg_integer(),
          event_id: non_neg_integer(),
          type: atom(),
          type_id: non_neg_integer(),
          category: atom(),
          flags: non_neg_integer(),
          team: non_neg_integer(),
          count: non_neg_integer(),
          object_id: non_neg_integer(),
          failure_ms: non_neg_integer(),
          location: non_neg_integer(),
          parent: non_neg_integer(),
          medal_points: non_neg_integer(),
          display_order: non_neg_integer(),
          text_id: non_neg_integer(),
          other_team_text_id: non_neg_integer(),
          initial?: boolean(),
          dynamic_max?: boolean()
        }

  @type template :: %{
          id: non_neg_integer(),
          world_id: non_neg_integer(),
          world_zone_id: non_neg_integer(),
          type: non_neg_integer(),
          name_text_id: non_neg_integer(),
          failure_ms: non_neg_integer(),
          location: non_neg_integer(),
          parent: non_neg_integer(),
          min_level: non_neg_integer(),
          flags: non_neg_integer(),
          objectives: [objective()],
          teams: [non_neg_integer()],
          custom_stats: [map()]
        }

  @doc "The objective type atom for a `publicEventObjectiveTypeEnum` value."
  def objective_type(id), do: Map.get(@objective_types, id, :unknown)

  @doc "The `publicEventObjectiveTypeEnum` value of an objective type atom."
  def objective_type_id(atom) do
    Enum.find_value(@objective_types, fn {id, a} -> if a == atom, do: id end)
  end

  @doc "The template of event `id` (nil when the client has no such event)."
  @spec template(non_neg_integer()) :: template() | nil
  def template(id) do
    key = {__MODULE__, :template, id}

    case :persistent_term.get(key, :none) do
      :none ->
        template = build(id)
        if template, do: :persistent_term.put(key, template)
        template

      template ->
        template
    end
  end

  @doc "Event ids of a world (`PublicEvent.worldId`)."
  @spec world_events(non_neg_integer()) :: [non_neg_integer()]
  def world_events(world_id), do: world_id |> Store.get_world_public_events() |> Enum.map(& &1.id) |> Enum.sort()

  @doc "The objective `objective_id` of event `event_id`."
  def objective(event_id, objective_id) do
    case template(event_id) do
      nil -> nil
      t -> Enum.find(t.objectives, &(&1.id == objective_id))
    end
  end

  @doc "A PublicEventVote row (duration and option texts)."
  def vote(vote_id) do
    case Store.get(:public_event_votes, vote_id) do
      {:ok, row} ->
        options =
          for i <- 0..4,
              text = Map.get(row, String.to_atom("localizedTextIdOption0#{i}"), 0),
              text != 0,
              do: i

        %{id: vote_id, duration_ms: row.durationMS, options: options}

      :error ->
        nil
    end
  end

  @doc "The event's name from the client's text table."
  def name(%{name_text_id: id}), do: text(id)
  def name(id) when is_integer(id), do: if(t = template(id), do: name(t), else: "Public event #{id}")

  @doc "An objective's description from the client's text table."
  def objective_text(%{text_id: id}), do: text(id)

  defp text(0), do: ""

  defp text(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} when is_binary(text) -> text
      _ -> ""
    end
  rescue
    _ -> ""
  end

  @doc "Forget cached templates (after reloading static data)."
  def reset do
    for {{__MODULE__, :template, _} = key, _} <- :persistent_term.get(), do: :persistent_term.erase(key)
    :persistent_term.erase({__MODULE__, :heal_index})
    :ok
  end

  # An objective whose text says what heals its units ("Use medicine to heal $m(creature=23837)",
  # Infestation's 231) counts a player's heal that lands on one of them, whatever its type
  # (`PublicEvent.healed/6`). The creature is the text's (`$m(creature=N)`, `$(creature=N)`,
  # `$creature=N`); an objective that names none counts a heal of any creature.
  @heal_text ~r/\bheal(?:s|ed|ing)?\b/i
  @creature_text ~r/\$[mp]?\(?creature=(\d+)/

  @doc """
  The public event objectives that count a heal of `creature_id`: `[{event id, objective id}]`.
  An objective's matter is its text's: it says "heal" and names the creature to be healed (or,
  naming none, any creature). Used by `PublicEvent.healed/6` and the zone's heal path
  (`BezgelorWorld.Zone.PublicEvents.creature_healed/6`).
  """
  @spec heal_objectives(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def heal_objectives(creature_id) when is_integer(creature_id) do
    index = heal_index()
    Map.get(index.named, creature_id, []) ++ index.any
  end

  def heal_objectives(_creature_id), do: []

  @doc """
  Does a public event objective's text say to heal a unit of `creature_id`? (An objective that
  names no creature does not: its text says nothing about this one.) Such a unit stands wounded
  in its world, so a heal has something to restore (`BezgelorWorld.Zone.WoundedUnits`).
  """
  @spec heal_target?(non_neg_integer()) :: boolean()
  def heal_target?(creature_id) when is_integer(creature_id),
    do: Map.has_key?(heal_index().named, creature_id)

  def heal_target?(_creature_id), do: false

  defp heal_index do
    case :persistent_term.get({__MODULE__, :heal_index}, nil) do
      nil ->
        index = build_heal_index()

        # Static data not loaded yet (a test without the Store): don't cache.
        if index.named != %{} or index.any != [],
          do: :persistent_term.put({__MODULE__, :heal_index}, index)

        index

      index ->
        index
    end
  end

  defp build_heal_index do
    Enum.reduce(Store.list(:public_event_objectives), %{named: %{}, any: []}, fn row, index ->
      with %{id: objective_id, publicEventId: event_id}
           when is_integer(objective_id) and is_integer(event_id) <- row,
           text when is_binary(text) <- text(Map.get(row, :localizedTextId, 0)),
           true <- Regex.match?(@heal_text, text) do
        crediting = {event_id, objective_id}

        case @creature_text
             |> Regex.scan(text)
             |> Enum.map(fn [_, id] -> String.to_integer(id) end)
             |> Enum.uniq() do
          [] ->
            %{index | any: index.any ++ [crediting]}

          ids ->
            named =
              Enum.reduce(ids, index.named, fn id, named ->
                Map.update(named, id, [crediting], &(&1 ++ [crediting]))
              end)

            %{index | named: named}
        end
      else
        _ -> index
      end
    end)
  end

  defp build(id) do
    case Store.get_public_event(id) do
      {:ok, row} ->
        objectives =
          id
          |> Store.get_public_event_objectives()
          |> Enum.map(&objective_row/1)
          |> Enum.sort_by(&{&1.display_order, &1.id})

        teams = objectives |> Enum.map(& &1.team) |> Enum.uniq() |> Enum.sort()

        custom_stats =
          :public_event_custom_stats
          |> Store.list()
          |> Enum.filter(&(&1.publicEventId == id))
          |> Enum.sort_by(& &1.statIndex)

        %{
          id: id,
          world_id: row.worldId,
          world_zone_id: row.worldZoneId,
          type: row.publicEventTypeEnum,
          name_text_id: row.localizedTextIdName,
          failure_ms: row.failureTimeMs,
          location: row.worldLocation2Id,
          parent: row.publicEventIdParent,
          min_level: row.minPlayerLevel,
          flags: row.publicEventFlags,
          objectives: objectives,
          teams: if(teams == [], do: [1], else: teams),
          custom_stats: custom_stats
        }

      :error ->
        nil
    end
  end

  defp objective_row(o) do
    flags = Map.get(o, :publicEventObjectiveFlags, 0)
    type_id = Map.get(o, :publicEventObjectiveTypeEnum, 0)

    %{
      id: o.id,
      event_id: o.publicEventId,
      type: objective_type(type_id),
      type_id: type_id,
      category: Map.get(@categories, Map.get(o, :publicEventObjectiveCategoryEnum, 0), :main),
      flags: flags,
      type_flags: Map.get(o, :publicEventObjectiveTypeSpecificFlags, 0),
      team: Map.get(o, :publicEventTeamId, 1),
      count: Map.get(o, :count, 0),
      object_id: Map.get(o, :objectId, 0),
      failure_ms: Map.get(o, :failureTimeMs, 0),
      location: Map.get(o, :worldLocation2Id, 0),
      parent: Map.get(o, :publicEventObjectiveIdParent, 0),
      medal_points: Map.get(o, :medalPointValue, 0),
      display_order: Map.get(o, :displayOrder, 0),
      text_id: Map.get(o, :localizedTextId, 0),
      other_team_text_id: Map.get(o, :localizedTextIdOtherTeam, 0),
      start_text_id: Map.get(o, :localizedTextIdStart, 0),
      initial?: Bitwise.band(flags, @flag_initial) != 0,
      dynamic_max?: Bitwise.band(flags, @flag_dynamic_max) != 0
    }
  end
end
