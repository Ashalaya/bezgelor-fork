defmodule BezgelorWorld.Quest.LiveEventGivers do
  @moduledoc """
  Quests a live event's unit gives, which are offered only while that event is on.

  A holiday's quest giver is a unit of the event (`BezgelorWorld.LiveEvents`,
  `designed_live_event_spawns.json`). One that takes in a quest too stands on after the event for a
  player with that quest finished (`BezgelorWorld.Zone.LiveEventHooks`), and offers nothing then.
  The Winterfest dailies are not scheduled as quests themselves (`periodicQuestGroupId` 0, no
  rotation): they are offered every day of the event.

  This is the rule in general terms: every quest given or received by a unit the event puts up is
  a quest of that event. The units come from `designed_live_event_spawns.json`
  (`BezgelorWorld.LiveEvents`), the relations from Creature2's `questIdGiven`/`questIdReceive`
  (`BezgelorWorld.Quest.Relations`). A quest given by a unit of two events belongs to both (the
  first in definition order is reported). A quest an event's unit receives but does not give (a
  hand-in of a quest another unit starts) is not taken by the rule: it is not offered by the
  event's unit in the first place.

  `QuestLog.accept/3` refuses such a quest with `:event_closed` while its event is off, and
  `BezgelorWorld.Why.QuestRefusal` says so in the player's words. Designed reading
  (docs/design/designed-values.md, Quests).
  """

  alias BezgelorWorld.{LiveEvents}
  alias BezgelorWorld.Quest.Relations

  @doc "The event a quest is given by an event's unit, or nil."
  @spec event_of(non_neg_integer()) :: String.t() | nil
  def event_of(quest_id) when is_integer(quest_id) do
    case Map.get(index(), quest_id) do
      nil -> nil
      event -> event
    end
  end

  def event_of(_quest_id), do: nil

  @doc """
  May the quest be offered now? False only for a quest of an event that is off (`index/0`).
  The dialog of a unit (`BezgelorWorld.Quest.ClientActivation`) asks this before it offers one.
  """
  @spec offerable?(non_neg_integer()) :: boolean()
  def offerable?(quest_id) do
    case event_of(quest_id) do
      nil -> true
      event -> LiveEvents.active?(event)
    end
  end

  @doc "The quests the events' units give: `%{quest_id => event id}`."
  @spec index() :: %{non_neg_integer() => String.t()}
  def index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        index = build()
        :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  @doc "Drop the cache (after reloading static data)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :index})
    :ok
  end

  # A quest an event names (`quest_ids` in designed_live_events.json) belongs to it even when its giver
  # is a unit of another event: the SuperMall's quests are given by Papa Phineas, a Winterfest unit.
  defp build do
    named =
      for %{id: event, quest_ids: ids} <- LiveEvents.definitions(),
          id <- ids,
          into: %{},
          do: {id, event}

    for %{id: event} <- LiveEvents.definitions(), reduce: named do
      acc ->
        creatures = event_creatures(event)

        for creature <- creatures,
            quest_id <- Relations.given_by(creature),
            not Map.has_key?(acc, quest_id),
            reduce: acc do
          acc -> Map.put(acc, quest_id, event)
        end
    end
  end

  defp event_creatures(event) do
    for %{} = definition <- LiveEvents.event_spawn_defs(event), do: definition.creature_id
  end
end
