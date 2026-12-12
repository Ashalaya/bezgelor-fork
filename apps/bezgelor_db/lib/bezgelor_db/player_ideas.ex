defmodule BezgelorDb.PlayerIdeas do
  @moduledoc """
  The suggestions players send with `/c idea` (`BezgelorDb.Schema.PlayerIdea`): stored by the game
  server, listed to their author in the game and on the website, and to staff on `/admin/ideas`.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.PlayerIdea

  # The most ideas one page holds.
  @per_page_max 50

  @doc "Store a new idea (status `new`)."
  @spec create(map()) :: {:ok, PlayerIdea.t()} | {:error, Ecto.Changeset.t()}
  def create(attrs), do: %PlayerIdea{} |> PlayerIdea.changeset(attrs) |> Repo.insert()

  @spec get(integer()) :: PlayerIdea.t() | nil
  def get(id), do: Repo.get(PlayerIdea, id)

  @doc "Set an idea's status (one of `PlayerIdea.statuses/0`)."
  @spec set_status(PlayerIdea.t(), String.t()) ::
          {:ok, PlayerIdea.t()} | {:error, Ecto.Changeset.t()}
  def set_status(%PlayerIdea{} = idea, status),
    do: idea |> PlayerIdea.status_changeset(status) |> Repo.update()

  @doc "The most ideas a page returns at once."
  def per_page_max, do: @per_page_max

  @doc "An account's own ideas, newest first."
  @spec list_for_account(integer(), pos_integer()) :: [PlayerIdea.t()]
  def list_for_account(account_id, limit \\ 20) when is_integer(account_id) do
    account_id |> of_account() |> newest_first() |> limit(^limit) |> Repo.all()
  end

  @doc "One page of an account's own ideas, newest first; page 1 is the newest."
  @spec page_for_account(integer(), pos_integer(), pos_integer()) :: [PlayerIdea.t()]
  def page_for_account(account_id, page, per_page \\ @per_page_max) when is_integer(account_id),
    do: account_id |> of_account() |> page(page, per_page)

  @spec count_for_account(integer()) :: non_neg_integer()
  def count_for_account(account_id) when is_integer(account_id),
    do: account_id |> of_account() |> Repo.aggregate(:count)

  @doc "One page of every idea for staff, newest first; `status` nil or \"\" is any status."
  @spec page_all(String.t() | nil, pos_integer(), pos_integer()) :: [PlayerIdea.t()]
  def page_all(status, page, per_page \\ @per_page_max),
    do: status |> with_status() |> page(page, per_page)

  @doc "How many ideas have `status` (nil or \"\": all of them)."
  @spec count(String.t() | nil) :: non_neg_integer()
  def count(status \\ nil), do: status |> with_status() |> Repo.aggregate(:count)

  @doc "`%{status => number of ideas}`."
  @spec status_counts() :: %{String.t() => non_neg_integer()}
  def status_counts do
    from(i in PlayerIdea, group_by: i.status, select: {i.status, count(i.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "How many ideas an account sent at or after `since` (the hourly limit)."
  @spec count_since(integer(), DateTime.t()) :: non_neg_integer()
  def count_since(account_id, %DateTime{} = since),
    do: account_id |> since(since) |> Repo.aggregate(:count)

  @doc "When an account sent its earliest idea at or after `since`, or nil."
  @spec first_since(integer(), DateTime.t()) :: DateTime.t() | nil
  def first_since(account_id, %DateTime{} = since),
    do: account_id |> since(since) |> Repo.aggregate(:min, :inserted_at)

  @doc "When an account last sent an idea, or nil."
  @spec last_filed_at(integer()) :: DateTime.t() | nil
  def last_filed_at(account_id),
    do: account_id |> of_account() |> Repo.aggregate(:max, :inserted_at)

  defp of_account(account_id), do: where(PlayerIdea, [i], i.account_id == ^account_id)

  defp since(account_id, since),
    do: account_id |> of_account() |> where([i], i.inserted_at >= ^since)

  defp with_status(status) when status in [nil, ""], do: PlayerIdea
  defp with_status(status), do: where(PlayerIdea, [i], i.status == ^status)

  defp newest_first(query), do: order_by(query, desc: :inserted_at, desc: :id)

  defp page(query, page, per_page) do
    per_page = per_page |> max(1) |> min(@per_page_max)

    query
    |> newest_first()
    |> limit(^per_page)
    |> offset(^((max(page, 1) - 1) * per_page))
    |> Repo.all()
  end
end
