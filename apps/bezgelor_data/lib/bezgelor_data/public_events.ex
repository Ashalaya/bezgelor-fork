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
    28 => :virtual_item_deposit,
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
          target_group: non_neg_integer(),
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

    case :persistent_term.get({__MODULE__, :depot_by_creature}, nil) do
      nil -> :ok
      _ -> :persistent_term.erase({__MODULE__, :depot_by_creature})
    end

    :ok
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

  @doc """
  An objective of a template from its PublicEventObjective row (the reading of each column lives in
  `apps/bezgelor_data/priv/semantics/public_event_objectives.json`).
  """
  @spec objective_row(map()) :: objective()
  def objective_row(o) do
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
      target_group: Map.get(o, :targetGroupIdRewardPane, 0),
      medal_points: Map.get(o, :medalPointValue, 0),
      display_order: Map.get(o, :displayOrder, 0),
      text_id: Map.get(o, :localizedTextId, 0),
      other_team_text_id: Map.get(o, :localizedTextIdOtherTeam, 0),
      start_text_id: Map.get(o, :localizedTextIdStart, 0),
      initial?: Bitwise.band(flags, @flag_initial) != 0,
      dynamic_max?: Bitwise.band(flags, @flag_dynamic_max) != 0
    }
  end

  @doc """
  A VirtualItem row: what an objective of type 22 collects (a name, an icon, a quality; the items live
  on the event, not in the bags).
  """
  @spec virtual_item(non_neg_integer()) :: map() | nil
  def virtual_item(id), do: row(:virtual_items, id)

  @doc "A PublicEventVirtualItemDepot row: the depot creature and the virtual items it takes."
  @spec virtual_item_depot(non_neg_integer()) :: map() | nil
  def virtual_item_depot(id), do: row(:public_event_virtual_item_depots, id)

  @doc "The VirtualItem ids a PublicEventVirtualItemDepot row takes."
  @spec virtual_item_depot_items(non_neg_integer()) :: [non_neg_integer()]
  def virtual_item_depot_items(id) do
    case virtual_item_depot(id) do
      nil -> []
      depot -> for i <- 0..5, item = Map.get(depot, :"virtualItemId0#{i}", 0), item != 0, do: item
    end
  end

  @doc """
  The creatures a VirtualCollect (22) or VirtualItemDeposit (28) objective's item comes from, as the
  client row says: a TargetGroup of the objective (`targetGroupIdRewardPane`, expanded to the creatures
  that group lists) or, where the group names none, the creatures its text names (`$m(creature=N)`,
  `$(creature=N)`). `[]` for any other objective.
  """
  @spec virtual_source_units(objective()) :: [non_neg_integer()]
  def virtual_source_units(%{type: type, target_group: group} = objective)
      when type in [:virtual_collect, :virtual_item_deposit] do
    case if(group in [nil, 0], do: [], else: BezgelorData.Paths.target_group_creatures(group)) do
      [] -> text_creatures(objective)
      creatures -> creatures
    end
  end

  def virtual_source_units(_objective), do: []

  # `$m(creature=67965)`, `$(creature=67965)`, `$creature=67965` in the objective's text.
  defp text_creatures(%{text_id: id}) when is_integer(id) and id > 0 do
    ~r/\$[mp]?\(?creature=(\d+)/
    |> Regex.scan(text(id))
    |> Enum.map(fn [_, creature_id] -> String.to_integer(creature_id) end)
    |> Enum.uniq()
  end

  defp text_creatures(_objective), do: []

  @doc "The PublicEventVirtualItemDepot id of a depot creature (`creature2Id`), or nil."
  @spec virtual_item_depot_for_creature(non_neg_integer()) :: non_neg_integer() | nil
  def virtual_item_depot_for_creature(creature_id) when is_integer(creature_id) do
    by_creature() |> Map.get(creature_id)
  end

  def virtual_item_depot_for_creature(_creature_id), do: nil

  defp by_creature do
    case :persistent_term.get({__MODULE__, :depot_by_creature}, nil) do
      nil ->
        map = Map.new(Store.list(:public_event_virtual_item_depots), &{&1.creature2Id, &1.id})
        :persistent_term.put({__MODULE__, :depot_by_creature}, map)
        map

      map ->
        map
    end
  end

  defp row(table, id) do
    case Store.get(table, id) do
      {:ok, row} -> row
      :error -> nil
    end
  end
end
