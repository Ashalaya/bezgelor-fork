defmodule BezgelorDb.ConnectionLatency do
  @moduledoc """
  The connection round trips recorded per character session (#2498,
  `BezgelorDb.Schema.ConnectionLatency`): the context the connection's flush writes a row
  through, and the recent rows staff and tests read. Measurement only; nothing in the game
  depends on it.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.ConnectionLatency, as: Row

  @default_limit 50

  @doc "Store one session's numbers."
  @spec record(map()) :: {:ok, Row.t()} | {:error, Ecto.Changeset.t()}
  def record(attrs), do: %Row{} |> Row.changeset(attrs) |> Repo.insert()

  @doc """
  The most recent sessions, newest first: `limit` rows, only `character_id`'s when one is
  given. A character deleted since has no id left on its rows, so it cannot ask for them.
  """
  @spec recent(keyword()) :: [Row.t()]
  def recent(opts \\ []) do
    limit = Keyword.get(opts, :limit, @default_limit)
    character_id = Keyword.get(opts, :character_id)

    Row
    |> maybe_for(character_id)
    |> order_by(desc: :started_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  defp maybe_for(query, nil), do: query
  defp maybe_for(query, character_id), do: where(query, [r], r.character_id == ^character_id)
end
