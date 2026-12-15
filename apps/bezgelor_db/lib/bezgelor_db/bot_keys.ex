defmodule BezgelorDb.BotKeys do
  @moduledoc """
  The keys bot programs sign in to Bot Link with (docs/plans/2026-12-14-player-bots-spec.md, section 12).

  A person signs in to the website and makes a key for each program. It is `blk_` and 32 random bytes; only
  its SHA-256 is kept, so it can be shown once and never again. It works on one realm, until it expires or
  is revoked. What its holder may do is not on the key: it is the account's `bots.run` permission, read again
  at every sign-in.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.BotLinkKey

  @prefix "blk_"
  @default_days 90
  @max_days 365
  # A person's programs, not a key per run.
  @max_active 20

  @doc "Days a key works when the person does not choose."
  @spec default_days() :: pos_integer()
  def default_days, do: @default_days

  @doc "The longest a key may work, in days."
  @spec max_days() :: pos_integer()
  def max_days, do: @max_days

  @doc """
  Make a key for an account's program. `{:ok, row, key}`: `key` is the only copy.
  Options: `days:` (1 to #{@max_days}, default #{@default_days}).
  """
  @spec issue(integer(), integer(), String.t(), keyword()) ::
          {:ok, BotLinkKey.t(), String.t()}
          | {:error, :invalid_name | :invalid_days | :too_many_keys}
  def issue(account_id, realm_id, name, opts \\ []) do
    name = name |> to_string() |> String.trim()
    days = Keyword.get(opts, :days, @default_days)

    cond do
      name == "" or String.length(name) > 60 or not String.printable?(name) ->
        {:error, :invalid_name}

      not (is_integer(days) and days in 1..@max_days) ->
        {:error, :invalid_days}

      length(active(account_id, realm_id)) >= @max_active ->
        {:error, :too_many_keys}

      true ->
        key = @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

        row =
          Repo.insert!(%BotLinkKey{
            account_id: account_id,
            realm_id: realm_id,
            name: name,
            key_hash: hash(key),
            expires_at: DateTime.add(now(), days, :day)
          })

        {:ok, row, key}
    end
  end

  @doc """
  The row of a key that works on this realm now, and notes its use. Every refusal is the same `:error`,
  so that an answer built on it cannot say whether a key exists.
  """
  @spec verify(term(), integer()) :: {:ok, BotLinkKey.t()} | :error
  def verify(@prefix <> _ = key, realm_id) when byte_size(key) < 100 do
    row =
      Repo.one(
        from(k in BotLinkKey,
          where:
            k.key_hash == ^hash(key) and k.realm_id == ^realm_id and is_nil(k.revoked_at) and
              k.expires_at > ^now()
        )
      )

    if row do
      Repo.update_all(from(k in BotLinkKey, where: k.id == ^row.id), set: [last_used_at: now()])
      {:ok, row}
    else
      :error
    end
  end

  def verify(_key, _realm_id), do: :error

  @doc "Whether this key still works (a live connection checks it again now and then)."
  @spec valid?(integer()) :: boolean()
  def valid?(id),
    do:
      Repo.exists?(
        from(k in BotLinkKey,
          where: k.id == ^id and is_nil(k.revoked_at) and k.expires_at > ^now()
        )
      )

  @doc "An account's keys on a realm, newest first, the expired and revoked ones included."
  @spec list(integer(), integer()) :: [BotLinkKey.t()]
  def list(account_id, realm_id) do
    Repo.all(
      from(k in BotLinkKey,
        where: k.account_id == ^account_id and k.realm_id == ^realm_id,
        order_by: [desc: k.inserted_at, desc: k.id]
      )
    )
  end

  @doc "Every key that works on a realm, newest use first (the admin page)."
  @spec list_active(integer()) :: [BotLinkKey.t()]
  def list_active(realm_id) do
    Repo.all(
      from(k in BotLinkKey,
        where: k.realm_id == ^realm_id and is_nil(k.revoked_at) and k.expires_at > ^now(),
        order_by: [desc_nulls_last: k.last_used_at, desc: k.id],
        limit: 500
      )
    )
  end

  @doc "An account's key `id` with a new expiry, `days` from now. Not a revoked one."
  @spec renew(integer(), integer(), pos_integer()) :: {:ok, BotLinkKey.t()} | {:error, :not_found}
  def renew(account_id, id, days \\ @default_days) when days in 1..@max_days do
    change_row(
      from(k in BotLinkKey,
        where: k.account_id == ^account_id and k.id == ^id and is_nil(k.revoked_at)
      ),
      expires_at: DateTime.add(now(), days, :day)
    )
  end

  @doc """
  Revoke a key: the account's own (`account_id`), or any (`:any`, for staff). It emits
  `[:bezgelor, :bots, :key_revoked]`, on which Bot Link closes the key's connections.
  """
  @spec revoke(integer() | :any, integer()) :: {:ok, BotLinkKey.t()} | {:error, :not_found}
  def revoke(account_id, id) do
    query = from(k in BotLinkKey, where: k.id == ^id and is_nil(k.revoked_at))
    query = if account_id == :any, do: query, else: where(query, [k], k.account_id == ^account_id)

    with {:ok, key} <- change_row(query, revoked_at: now()) do
      :telemetry.execute([:bezgelor, :bots, :key_revoked], %{count: 1}, %{key_id: id, account_id: key.account_id})
      {:ok, key}
    end
  end

  defp change_row(query, set) do
    case Repo.update_all(select(query, [k], k), set: set) do
      {1, [row]} -> {:ok, row}
      _ -> {:error, :not_found}
    end
  end

  defp active(account_id, realm_id) do
    Enum.filter(
      list(account_id, realm_id),
      &(is_nil(&1.revoked_at) and DateTime.after?(&1.expires_at, now()))
    )
  end

  defp hash(key), do: :crypto.hash(:sha256, key)
  defp now, do: DateTime.truncate(DateTime.utc_now(), :second)
end
