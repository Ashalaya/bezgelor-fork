defmodule BezgelorDb.PublicEvents do
  @moduledoc """
  Public event history (`BezgelorDb.Schema.PublicEventRun`,
  `BezgelorDb.Schema.PublicEventParticipation`): written by the zone when an
  event finishes, read by the portal (history, per-event stats, a
  character's completions).
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{PublicEventParticipation, PublicEventRun}

  @doc """
  Record a finished event and its participants (`[%{character_id, result,
  tier, contribution, stats}]`) in one transaction.
  """
  @spec record_run(map(), [map()]) :: {:ok, PublicEventRun.t()} | {:error, term()}
  def record_run(attrs, participations) do
    Repo.transaction(fn ->
      run = %PublicEventRun{} |> PublicEventRun.changeset(attrs) |> Repo.insert!()

      Enum.each(participations, fn p ->
        %PublicEventParticipation{}
        |> PublicEventParticipation.changeset(
          Map.merge(p, %{run_id: run.id, event_id: run.event_id, finished_at: run.finished_at})
        )
        |> Repo.insert!(on_conflict: :nothing)
      end)

      run
    end)
  end

  @doc "Has the character finished event `event_id` successfully before?"
  @spec succeeded?(integer(), integer()) :: boolean()
  def succeeded?(character_id, event_id) do
    from(p in PublicEventParticipation,
      where: p.character_id == ^character_id and p.event_id == ^event_id and p.result == "success",
      select: 1,
      limit: 1
    )
    |> Repo.exists?()
  end

  @doc "The most recent runs, newest first (optionally of one event)."
  @spec recent_runs(pos_integer(), integer() | nil) :: [PublicEventRun.t()]
  def recent_runs(limit \\ 50, event_id \\ nil) do
    PublicEventRun
    |> then(&if(event_id, do: where(&1, [r], r.event_id == ^event_id), else: &1))
    |> order_by(desc: :finished_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Per event: runs, successes, failures, average duration (ms) and participants."
  @spec event_stats() :: [map()]
  def event_stats do
    from(r in PublicEventRun,
      group_by: r.event_id,
      select: %{
        event_id: r.event_id,
        runs: count(r.id),
        successes: sum(fragment("CASE WHEN ? = 'success' THEN 1 ELSE 0 END", r.result)),
        failures: sum(fragment("CASE WHEN ? = 'failure' THEN 1 ELSE 0 END", r.result)),
        avg_duration_ms: avg(r.duration_ms),
        participants: sum(r.participants)
      },
      order_by: [desc: count(r.id)]
    )
    |> Repo.all()
    |> Enum.map(fn s ->
      %{
        s
        | successes: to_int(s.successes),
          failures: to_int(s.failures),
          participants: to_int(s.participants),
          avg_duration_ms: to_int(s.avg_duration_ms)
      }
    end)
  end

  @doc "A character's events, newest first."
  @spec for_character(integer(), pos_integer()) :: [PublicEventParticipation.t()]
  def for_character(character_id, limit \\ 50) do
    PublicEventParticipation
    |> where([p], p.character_id == ^character_id)
    |> order_by(desc: :finished_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "A character's medal counts: `%{completed, bronze, silver, gold}`."
  @spec medals(integer()) :: map()
  def medals(character_id) do
    rows =
      from(p in PublicEventParticipation,
        where: p.character_id == ^character_id and p.result == "success",
        group_by: p.tier,
        select: {p.tier, count(p.id)}
      )
      |> Repo.all()
      |> Map.new()

    %{
      completed: rows |> Map.values() |> Enum.sum(),
      bronze: Map.get(rows, 1, 0),
      silver: Map.get(rows, 2, 0),
      gold: Map.get(rows, 3, 0)
    }
  end

  defp to_int(nil), do: 0
  defp to_int(%Decimal{} = d), do: d |> Decimal.round() |> Decimal.to_integer()
  defp to_int(n) when is_float(n), do: round(n)
  defp to_int(n), do: n
end
