defmodule BezgelorDb.RunRewards do
  @moduledoc """
  What a public event's run has paid each character today
  (`BezgelorWorld.PublicEvent.Run.reward/5`): the steps (objective ids) of a station or the Main
  Event already paid. A step is paid at most once a day per character, the day turning over with
  the dailies (10:00 UTC, `BezgelorWorld.Quest.QuestLog.next_reset/2`). The row holds the quest
  day's own date (`paid_on`), so a relog, a restart or a second run the same day does not pay it
  again, and the next day's first completion does.

  `mark_paid/3` is one atomic upsert guarded by `paid_on`: two completions at the same moment on
  the same day cannot both add a step.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.RunReward

  @doc "The quest day a moment belongs to: the date of its 10:00 UTC reset (`QuestLog`'s day)."
  @spec day(DateTime.t()) :: Date.t()
  def day(%DateTime{} = now) do
    now
    |> DateTime.add(-10 * 3600, :second)
    |> DateTime.to_date()
  end

  @doc "The step ids paid to `character_id` on the day `now` belongs to (an empty MapSet when none)."
  @spec paid_today(integer(), DateTime.t()) :: MapSet.t()
  def paid_today(character_id, %DateTime{} = now) do
    day = day(now)

    case Repo.get(RunReward, character_id) do
      %{paid_on: ^day, steps: steps} -> MapSet.new(steps || [])
      _ -> MapSet.new()
    end
  rescue
    # (a caller without the database, a test of the rule alone: nothing is paid yet)
    _ -> MapSet.new()
  end

  @doc "Whether `step` is already paid to `character_id` on `now`'s day."
  @spec paid_today?(integer(), integer(), DateTime.t()) :: boolean()
  def paid_today?(character_id, step, %DateTime{} = now),
    do: MapSet.member?(paid_today(character_id, now), step)

  @doc """
  Mark `steps` paid to `character_id` on `now`'s day, adding them to what was already paid that
  day: `{:ok, total}` with the day's step count, or `{:error, reason}`.
  """
  @spec mark_paid(integer(), [integer()], DateTime.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def mark_paid(character_id, steps, %DateTime{} = now) when is_list(steps) do
    paid_on = day(now)

    case Repo.transaction(fn -> merge_paid(character_id, steps, paid_on, now) end) do
      {:ok, total} -> {:ok, total}
      {:error, reason} -> {:error, reason}
    end
  rescue
    error -> {:error, error}
  end

  # The row taken for update, its day's steps merged with the new ones, and written back: two
  # completions at the same moment cannot both add a step.
  defp merge_paid(character_id, steps, paid_on, now) do
    current =
      from(r in RunReward, where: r.character_id == ^character_id, lock: "FOR UPDATE")
      |> Repo.one()

    merged =
      case current do
        %{paid_on: ^paid_on, steps: paid} when is_list(paid) -> Enum.uniq(paid ++ steps)
        _ -> Enum.uniq(steps)
      end

    row = %{
      character_id: character_id,
      paid_on: paid_on,
      steps: merged,
      inserted_at: DateTime.truncate(now, :second)
    }

    Repo.insert_all(RunReward, [row],
      on_conflict: [set: [paid_on: paid_on, steps: merged]],
      conflict_target: :character_id
    )

    length(merged)
  end
end
