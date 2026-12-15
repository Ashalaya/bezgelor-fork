defmodule BezgelorDb.BotTokens do
  @moduledoc """
  The tokens bot programs sign in to Bot Link with (docs/plans/2026-12-14-player-bots-spec.md, section 12).

  A person signs in to the website and makes a token for each program. It is `blt_` and 32 random bytes; only
  its SHA-256 is kept, so it can be shown once and never again. It works on one realm, until it expires or
  is revoked. What its holder may do is not on the token: it is the account's `bots.run` permission, read again
  at every sign-in.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.BotLinkToken

  @prefix "blt_"
  @default_days 30
  # A person's programs, not a token per run.
  @max_active 20

  @doc "How many days a token works: the server's setting (`BOTS_TOKEN_DAYS`), #{@default_days} unless it says otherwise."
  @spec days() :: pos_integer()
  def days, do: Application.get_env(:bezgelor_db, :bot_token_days, @default_days)

  @doc """
  Make a token for an account's program. `{:ok, row, token}`: `token` is the only copy.
  """
  @spec issue(integer(), integer(), String.t()) ::
          {:ok, BotLinkToken.t(), String.t()}
          | {:error, :invalid_name | :too_many_tokens}
  def issue(account_id, realm_id, name) do
    name = name |> to_string() |> String.trim()

    cond do
      name == "" or String.length(name) > 60 or not String.printable?(name) ->
        {:error, :invalid_name}

      length(active(account_id, realm_id)) >= @max_active ->
        {:error, :too_many_tokens}

      true ->
        token = @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

        row =
          Repo.insert!(%BotLinkToken{
            account_id: account_id,
            realm_id: realm_id,
            name: name,
            token_hash: hash(token),
            expires_at: DateTime.add(now(), days(), :day)
          })

        {:ok, row, token}
    end
  end

  @doc """
  The row of a token that works on this realm now, and notes its use. Every refusal is the same `:error`,
  so that an answer built on it cannot say whether a token exists.
  """
  @spec verify(term(), integer()) :: {:ok, BotLinkToken.t()} | :error
  def verify(@prefix <> _ = token, realm_id) when byte_size(token) < 100 do
    row =
      Repo.one(
        from(k in BotLinkToken,
          where:
            k.token_hash == ^hash(token) and k.realm_id == ^realm_id and is_nil(k.revoked_at) and
              k.expires_at > ^now()
        )
      )

    if row do
      Repo.update_all(from(k in BotLinkToken, where: k.id == ^row.id), set: [last_used_at: now()])
      {:ok, row}
    else
      :error
    end
  end

  def verify(_token, _realm_id), do: :error

  @doc "Whether this token still works (a live connection checks it again now and then)."
  @spec valid?(integer()) :: boolean()
  def valid?(id),
    do:
      Repo.exists?(
        from(k in BotLinkToken,
          where: k.id == ^id and is_nil(k.revoked_at) and k.expires_at > ^now()
        )
      )

  @doc "An account's tokens on a realm, newest first, the expired and revoked ones included."
  @spec list(integer(), integer()) :: [BotLinkToken.t()]
  def list(account_id, realm_id) do
    Repo.all(
      from(k in BotLinkToken,
        where: k.account_id == ^account_id and k.realm_id == ^realm_id,
        order_by: [desc: k.inserted_at, desc: k.id]
      )
    )
  end

  @doc "Every token that works on a realm, newest use first (the admin page)."
  @spec list_active(integer()) :: [BotLinkToken.t()]
  def list_active(realm_id) do
    Repo.all(
      from(k in BotLinkToken,
        where: k.realm_id == ^realm_id and is_nil(k.revoked_at) and k.expires_at > ^now(),
        order_by: [desc_nulls_last: k.last_used_at, desc: k.id],
        limit: 500
      )
    )
  end

  @doc "An account's token `id` with a new expiry, `days/0` from now. Not a revoked one."
  @spec renew(integer(), integer()) :: {:ok, BotLinkToken.t()} | {:error, :not_found}
  def renew(account_id, id) do
    change_row(
      from(k in BotLinkToken,
        where: k.account_id == ^account_id and k.id == ^id and is_nil(k.revoked_at)
      ),
      expires_at: DateTime.add(now(), days(), :day)
    )
  end

  @doc """
  Revoke a token: the account's own (`account_id`), or any (`:any`, for staff). It emits
  `[:bezgelor, :bots, :token_revoked]`, on which Bot Link closes the token's connections.
  """
  @spec revoke(integer() | :any, integer()) :: {:ok, BotLinkToken.t()} | {:error, :not_found}
  def revoke(account_id, id) do
    query = from(k in BotLinkToken, where: k.id == ^id and is_nil(k.revoked_at))
    query = if account_id == :any, do: query, else: where(query, [k], k.account_id == ^account_id)

    with {:ok, token} <- change_row(query, revoked_at: now()) do
      :telemetry.execute([:bezgelor, :bots, :token_revoked], %{count: 1}, %{
        token_id: id,
        account_id: token.account_id
      })

      {:ok, token}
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

  defp hash(token), do: :crypto.hash(:sha256, token)
  defp now, do: DateTime.truncate(DateTime.utc_now(), :second)
end
