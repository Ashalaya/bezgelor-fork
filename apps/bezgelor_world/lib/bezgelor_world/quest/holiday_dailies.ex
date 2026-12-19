defmodule BezgelorWorld.Quest.HolidayDailies do
  @moduledoc """
  The live events' rotating dailies: which of a holiday's repeatable quests a day offers.

  The client says which quests are offered together but not which ones a day draws. Its
  `PeriodicQuestSet` rows are the sets, one per side of a holiday: Winterfest's are set 71
  (Exile) and set 72 (Dominion), each in a `PeriodicQuestSetCategory` that offers one set. A
  set's `PeriodicQuestGroup` rows say how many quests of the group a day offers
  (`periodicQuestsOffered`, and `maxPeriodicQuestsAllowed` the most a player may hold), and a
  quest names its group in Quest2 `periodicQuestGroupId`. Winterfest's sets are two groups each,
  one of two quests offering one a day and one of four offering two: three a day a side.

  `apps/bezgelor_data/priv/data/designed_holiday_dailies.json` holds that, read once
  (`docs/design/provenance.md`: derived from those rows). The days are the dailies' own: the
  quest day starts at the 10:00 UTC reset of `Quest.QuestLog.next_reset/2`, so a quest completed
  today is offered again on the day after that reset.

  A day's draw is **designed** (`@designed`; docs/design/designed-values.md, Quests:
  "Winterfest's daily rotation"): no client table says which quests a group offers on a day. The
  draw is the group's quests in id order, turned by the day's number of days since the Gregorian
  epoch, and the first `offer` of them. It is the same for every player of the faction, a pure
  function of the date (a restart does not change it), another draw each day, and every quest of
  a group comes up within as many days as the group has.

  A set is offered only while its live event is on (`BezgelorWorld.LiveEvents.active?/1`).
  """

  alias BezgelorData.DataDir
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.QuestLog

  @file_name "designed_holiday_dailies.json"
  @completed 3
  @day_s 86_400

  # Designed (docs/design/designed-values.md, Quests: "Winterfest's daily rotation"): the
  # selection order out of a group, and that a group turns by one quest a day.
  @designed true

  @type set :: %{
          set: non_neg_integer(),
          event: String.t(),
          faction: non_neg_integer(),
          groups: [
            %{group: non_neg_integer(), offer: non_neg_integer(), quests: [non_neg_integer()]}
          ]
        }

  @doc """
  The day of `now`: the quest day, from the last 10:00 UTC reset to the next
  (`Quest.QuestLog.next_reset/2`), named by the date that reset fell on.
  """
  @spec day(DateTime.t()) :: Date.t()
  def day(%DateTime{} = now) do
    now
    |> then(&QuestLog.next_reset(1, &1))
    |> DateTime.add(-@day_s, :second)
    |> DateTime.to_date()
  end

  @doc """
  The quests `faction` is offered on the day of `now`, minus those its log holds completed and
  not reset yet, in id order. `[]` while the set's live event is off.
  """
  @spec offers(non_neg_integer() | nil, DateTime.t(), QuestLog.t()) :: [non_neg_integer()]
  def offers(faction, %DateTime{} = now, %QuestLog{} = log) do
    date = day(now)

    sets()
    |> Enum.filter(&(&1.faction == faction))
    |> Enum.filter(&on?/1)
    |> Enum.flat_map(&draw(&1, date))
    |> Enum.reject(&completed?(log, &1, now))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  Whether the rotation offers `quest_id` on the day of `now`, for the set's own side: its event is
  on and the day's draw includes it. A quest of no set is not the rotation's business (`true`).
  Without `log`, a quest the player has completed today counts as offered (the giver's offer reads
  the log's states itself).
  """
  @spec offered?(non_neg_integer(), DateTime.t(), QuestLog.t() | nil) :: boolean()
  def offered?(quest_id, %DateTime{} = now, log \\ nil) do
    case set_of(quest_id) do
      nil -> true
      set -> on?(set) and offered_now?(set, quest_id, now, log)
    end
  end

  @doc """
  Whether the rotation lets this player take `quest_id` now: false for a quest of a set while its
  event is off, for one of the day's selection the player has completed today, and for one of a
  set of the other faction. A quest of no set is not the rotation's business (`true`).
  """
  @spec available?(non_neg_integer(), non_neg_integer() | nil, DateTime.t(), QuestLog.t()) ::
          boolean()
  def available?(quest_id, faction, %DateTime{} = now, %QuestLog{} = log) do
    case set_of(quest_id) do
      nil -> true
      set -> set.faction == faction and on?(set) and offered_now?(set, quest_id, now, log)
    end
  end

  @doc "Whether `quest_id` is one of the sets' daily quests (of any side)."
  @spec rotation?(non_neg_integer()) :: boolean()
  def rotation?(quest_id), do: set_of(quest_id) != nil

  defp offered_now?(set, quest_id, now, log) do
    quest_id in draw(set, day(now)) and
      (log == nil or not completed?(log, quest_id, now))
  end

  defp on?(set), do: LiveEvents.active?(set.event)

  # The group's quests in id order, turned by the day and cut to the count it offers (@designed).
  defp draw(set, date) do
    days = Date.to_gregorian_days(date)

    Enum.flat_map(set.groups, fn group ->
      quests = Enum.sort(group.quests)
      turn = rem(days, length(quests))
      turned = Enum.drop(quests, turn) ++ Enum.take(quests, turn)
      Enum.take(turned, group.offer)
    end)
  end

  # A quest completed and not yet reset (QuestLog.next_reset/2).
  defp completed?(%QuestLog{quests: quests}, quest_id, now) do
    case Map.get(quests, quest_id) do
      %{state: @completed, reset: %DateTime{} = reset} -> DateTime.compare(now, reset) == :lt
      _ -> false
    end
  end

  defp set_of(quest_id) do
    Enum.find(sets(), fn set -> Enum.any?(set.groups, &(quest_id in &1.quests)) end)
  end

  defp sets do
    case :persistent_term.get({__MODULE__, :sets}, nil) do
      nil ->
        sets = load()
        :persistent_term.put({__MODULE__, :sets}, sets)
        sets

      sets ->
        sets
    end
  end

  defp load do
    with {:ok, body} <- File.read(DataDir.resolve(@file_name)),
         {:ok, %{"dailies" => rows}} <- Jason.decode(body) do
      for row <- rows do
        %{
          set: row["set"],
          event: row["event"],
          faction: row["faction"],
          groups:
            for group <- row["groups"] do
              %{
                group: group["group"],
                offer: group["offer"],
                quests: group["quests"] || []
              }
            end
        }
      end
    else
      error ->
        require Logger
        Logger.warning("[HolidayDailies] #{@file_name} not read: #{inspect(error)}")
        []
    end
  end

  @doc "Drop the sets read from the file (after changing it)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :sets})
    :ok
  end

  @doc false
  def designed?, do: @designed
end
