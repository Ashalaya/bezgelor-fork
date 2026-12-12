defmodule BezgelorApi.Handoff do
  @moduledoc """
  Live's answers to a test world (the handoff contract v1, `BezgelorProtocol.Handoff`;
  docs/design/test-world.md). Each function takes the decoded request body and the caller's
  realm id, and returns `{http_status, body}`. Only `BezgelorApi.Handoff.Router` calls them,
  after the signature check.

  | Call | Answer |
  |---|---|
  | `GET hello` | 200 `{versions, realm, database}`: the contract versions live speaks, live's realm and its database fingerprint (`BezgelorDb.DatabaseIdentity.fingerprint/0`, added within v1) |
  | `POST redeem` | 200 `{account: {id, email, email_verified}, standing: "ok", return_ticket}`; 403 `{standing: "banned"}` or `{standing: "suspended", days}`, or `{standing: "not_permitted"}` when the caller realm's row on live has a `required_permission` the account lacks (the entry gate); 404 unknown, expired, reused or mismatched key; 410 deleted account |
  | `POST return` | 200 `{session_key, realm}`; 403 banned or suspended; 404 bad ticket; 410 deleted |
  | `POST standing` | 200 `{standing: {"<id>": "ok" \\| "banned" \\| "suspended" \\| "deleted" \\| "unknown" \\| "not_permitted"}}` |

  `not_permitted` is an addition within v1 (a new value of an existing field): a test world that
  does not know it refuses an unknown 403 at its door and ignores the value in its sweep.

  Bad input is 400 `{error}`. Nothing here writes anything but live's own session key
  columns (`redeem` clears the key it spends, `return` issues a fresh one).
  """

  alias BezgelorApi.Handoff.Ticket
  alias BezgelorDb.{Accounts, Realms}

  require Logger

  @max_standing 500

  @doc "The contract versions this live speaks (configurable only to test a mismatch)."
  @spec versions() :: [pos_integer()]
  def versions do
    Keyword.get(BezgelorProtocol.Handoff.config(), :versions, [BezgelorProtocol.Handoff.version()])
  end

  @doc "`GET hello`."
  @spec hello(map(), pos_integer()) :: {200, map()}
  def hello(_params, _caller),
    do: {200, %{versions: versions(), realm: realm(), database: database_fingerprint()}}

  # A test world compares it with its own and refuses to open on live's database. Never fails
  # hello: an unreadable fingerprint is left out (an older test world ignores the field anyway).
  defp database_fingerprint do
    BezgelorDb.DatabaseIdentity.fingerprint()
  rescue
    _ -> nil
  end

  @doc "`POST redeem`: spends the session key live issued for the switch."
  @spec redeem(map(), pos_integer()) :: {pos_integer(), map()}
  def redeem(%{"email" => email, "session_key" => key, "account_id" => id}, caller)
      when is_binary(email) and byte_size(email) <= 254 and is_binary(key) and is_integer(id) and
             id > 0 do
    with true <- String.match?(key, ~r/\A[0-9A-Fa-f]{32}\z/) || {400, %{error: "bad_request"}},
         {:ok, account} <- Accounts.redeem_session_key(email, String.upcase(key), id) do
      # The key is spent either way: a refused account cannot try it again.
      case with(:ok <- standing(account), do: permitted(account.id, caller)) do
        :ok ->
          ticket = Ticket.mint(account.id, caller)

          {200,
           %{
             account: %{
               id: account.id,
               email: account.email,
               email_verified: Accounts.email_verified?(account)
             },
             standing: "ok",
             return_ticket: ticket
           }}

        refused ->
          refused
      end
    else
      {:error, :not_found} -> {404, %{error: "not_found"}}
      {status, body} -> {status, body}
    end
  end

  def redeem(_params, _caller), do: {400, %{error: "bad_request"}}

  @doc "`POST return`: a live session key for an account that crossed to the caller."
  @spec return(map(), pos_integer()) :: {pos_integer(), map()}
  def return(%{"account_id" => id, "return_ticket" => ticket}, caller)
      when is_integer(id) and id > 0 do
    with :ok <- Ticket.verify(ticket, id, caller) |> ticket_result(),
         account when not is_nil(account) <-
           Accounts.get_by_id(id) || {404, %{error: "not_found"}},
         :ok <- since_credentials_changed(ticket, account),
         :ok <- standing(account),
         {:ok, raw_key} <- Accounts.issue_session_key(account) do
      {200, %{session_key: Accounts.encode_session_key(raw_key), realm: realm()}}
    else
      {:error, %Ecto.Changeset{}} -> {500, %{error: "internal"}}
      {status, body} -> {status, body}
    end
  end

  def return(_params, _caller), do: {400, %{error: "bad_request"}}

  # A ticket from before a password reset or a change of address buys nothing.
  defp since_credentials_changed(_ticket, %{web_sessions_revoked_at: nil}), do: :ok

  defp since_credentials_changed(ticket, %{web_sessions_revoked_at: at}) do
    {:ok, <<_version, _account::32, _realm::32, issued::64, _::binary>>} =
      Base.url_decode64(ticket, padding: false)

    if issued > DateTime.to_unix(at), do: :ok, else: {404, %{error: "bad_ticket"}}
  end

  defp ticket_result(:ok), do: :ok
  defp ticket_result({:error, _reason}), do: {404, %{error: "bad_ticket"}}

  @doc "`POST standing`: live's standing of up to #{@max_standing} accounts."
  @spec standing_of(map(), pos_integer()) :: {pos_integer(), map()}
  def standing_of(%{"account_ids" => ids}, caller)
      when is_list(ids) and length(ids) <= @max_standing do
    if Enum.all?(ids, &(is_integer(&1) and &1 > 0 and &1 < 4_294_967_296)) do
      standing =
        ids
        |> Enum.uniq()
        |> Accounts.standing()
        |> not_permitted(caller)
        |> Map.new(fn {id, s} -> {Integer.to_string(id), s} end)

      {200, %{standing: standing}}
    else
      {400, %{error: "bad_request"}}
    end
  end

  def standing_of(_params, _caller), do: {400, %{error: "bad_request"}}

  # An account in good standing that no longer holds the caller realm's required permission is
  # "not_permitted", so the test world's sweep disconnects it. Without a gate on live (no row, or
  # a row without a requirement) nobody is permitted: the sweep empties the test world.
  defp not_permitted(standing, caller) do
    ok = for {id, "ok"} <- standing, do: id

    holders =
      case gate(caller) do
        {:ok, key} -> MapSet.new(BezgelorDb.Authorization.holders_on_realm(ok, key, caller))
        :no_gate -> MapSet.new()
      end

    Map.new(standing, fn
      {id, "ok"} -> {id, if(MapSet.member?(holders, id), do: "ok", else: "not_permitted")}
      other -> other
    end)
  end

  # The entry gate: the caller realm's row on live names the permission an account must hold
  # (Arboria's `testing.enter`). This is the check that counts: a modified client presenting a
  # live key at the test world's port directly ends here. It fails closed: a trusted test world
  # with no row on live, or a row without a requirement, admits nobody.
  defp permitted(account_id, caller) do
    case gate(caller) do
      {:ok, key} ->
        if BezgelorDb.Authorization.has_permission_on_realm?(account_id, key, caller) do
          :ok
        else
          Logger.info("[Handoff] redeem: account #{account_id} lacks #{key} for realm #{caller}")
          BezgelorDb.Authorization.log_realm_refusal(account_id, caller, key, "redeem")
          {403, %{standing: "not_permitted"}}
        end

      :no_gate ->
        Logger.warning(
          "[Handoff] redeem: realm #{caller} has no entry gate on live (no realm row, or no " <>
            "required_permission on it): nobody is admitted. Set it with put_realm(#{caller}, " <>
            "%{..., required_permission: \"testing.enter\"})"
        )

        {403, %{standing: "not_permitted"}}
    end
  end

  defp gate(caller) do
    case Realms.get_realm(caller) do
      %{required_permission: key} when is_binary(key) and key != "" -> {:ok, key}
      _ -> :no_gate
    end
  end

  # Deleted, banned or suspended: the same rules as live's own login.
  defp standing(account) do
    cond do
      Accounts.deleted?(account) ->
        {410, %{standing: "deleted"}}

      true ->
        case Accounts.check_suspension(account) do
          :ok ->
            :ok

          {:error, :account_banned} ->
            {403, %{standing: "banned"}}

          {:error, {:account_suspended, days}} ->
            {403, %{standing: "suspended", days: Float.round(days * 1.0, 1)}}
        end
    end
  end

  @doc """
  Live's realm as the test world shows it in its realm list and sends players back to: this
  node's own `realms` row (what live's own Change Realm shows), or its configuration when the
  row is missing.
  """
  @spec realm() :: map()
  def realm do
    id = BezgelorCore.Realm.id()
    world = Application.get_all_env(:bezgelor_world)

    case Realms.get_realm(id) do
      %{} = row ->
        %{
          id: id,
          name: row.name,
          address: row.address,
          port: row.port,
          flags: row.flags,
          type: to_string(row.type)
        }

      nil ->
        %{
          id: id,
          name: BezgelorCore.Realm.display_name(),
          address: Keyword.get(world, :public_address, "127.0.0.1"),
          port: Keyword.get(world, :port, 24000),
          flags: 0,
          type: "pve"
        }
    end
  end
end
