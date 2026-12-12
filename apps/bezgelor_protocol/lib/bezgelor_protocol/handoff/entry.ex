defmodule BezgelorProtocol.Handoff.Entry do
  @moduledoc """
  The test world's two crossings (`BezgelorProtocol.Handoff`), used only when `client?/0`:

    * **in** (`redeem/1`, from `BezgelorProtocol.Handler.WorldAuthHandler`): a player sent here
      by live's Change Realm presents a session key this world does not know. Live spends it
      (`redeem`) and answers with the account's identity and standing; the account is copied
      into this world's database with live's id (`BezgelorDb.Accounts.upsert_handoff_account/1`),
      the key is stored here as any session key, and live's return ticket is kept in memory.
      A new account then gets its ready-made characters (`BezgelorProtocol.StarterCharacters`).
    * **out** (`return/1`, from `BezgelorProtocol.Handler.RealmSelectHandler`): the player picks
      live's realm on this world's Change Realm. Live checks the ticket and the standing and
      issues a fresh live session key, which goes to the client in `ServerNewRealm` exactly as
      live's own switch does.

  Nothing is ever written to live: identity and bans pass one way.
  """

  alias BezgelorDb.Accounts
  alias BezgelorDb.Schema.Realm
  alias BezgelorProtocol.Handoff.Client

  require Logger

  @tickets :bezgelor_handoff_tickets
  @limits :bezgelor_handoff_entry_limits

  # Redeems this world sends live, before any call: per client address, and in total. Every
  # unknown key on the world port becomes a call to live, so junk logins are stopped here, well
  # under live's budget for entries (50 a second per peer, BezgelorApi.Handoff.Router).
  @default_entry_limit {5, 10_000}
  @default_entry_global_limit {20, 1_000}

  @doc """
  Creates the in-memory table of return tickets (by account id). Called once by the world
  application, which owns it, when the node is a test world.
  """
  @spec init_tickets() :: :ok
  def init_tickets do
    if :ets.whereis(@tickets) == :undefined do
      :ets.new(@tickets, [:named_table, :public, :set, read_concurrency: true])
    end

    if :ets.whereis(@limits) == :undefined do
      :ets.new(@limits, [:named_table, :public, :set, write_concurrency: true])
    end

    :ok
  end

  @doc """
  The redeem limits, `{count, window_ms}` each: `entry_limit` per client address and
  `entry_global_limit` for the whole world (handoff config keys of the same names).
  """
  @spec limits() :: keyword()
  def limits do
    config = BezgelorProtocol.Handoff.config()

    [
      entry_limit: Keyword.get(config, :entry_limit, @default_entry_limit),
      entry_global_limit: Keyword.get(config, :entry_global_limit, @default_entry_global_limit)
    ]
  end

  @doc false
  def reset_limits do
    if :ets.whereis(@limits) != :undefined, do: :ets.delete_all_objects(@limits)
    :ok
  end

  # Per address first (a refused address does not use the world's budget), then the total.
  defp entry_allowed?(ip) do
    limits = limits()

    (ip == nil or under?({:ip, ip}, limits[:entry_limit])) and
      under?(:global, limits[:entry_global_limit])
  end

  defp under?(key, {count, window_ms}) do
    if :ets.whereis(@limits) == :undefined do
      true
    else
      window = div(System.monotonic_time(:millisecond), window_ms)
      n = :ets.update_counter(@limits, {key, window}, 1, {{key, window}, 0})

      if n == 1 do
        # A new window: forget this key's older ones.
        :ets.select_delete(@limits, [{{{key, :"$1"}, :_}, [{:<, :"$1", window}], [true]}])
      end

      if n == count + 1 do
        Logger.warning("[Handoff] redeem: limit reached for #{describe(key)}; refusing until it passes")
      end

      n <= count
    end
  end

  defp describe(:global), do: "this world"
  defp describe({:ip, ip}), do: ip |> :inet.ntoa() |> to_string()

  @doc """
  Takes a player from live: `email`, the raw 16-byte `session_key` and `account_id` as the
  client sent them in `ClientHelloRealm`. Returns the local account, or an error the world
  auth handler logs and refuses with.
  """
  @spec redeem(
          %{email: String.t(), session_key: binary(), account_id: non_neg_integer()},
          :inet.ip_address() | nil
        ) :: {:ok, BezgelorDb.Schema.Account.t()} | {:error, atom() | tuple()}
  def redeem(packet, client_ip \\ nil)

  def redeem(%{email: email, session_key: raw_key, account_id: account_id}, client_ip)
      when is_binary(email) and is_binary(raw_key) and is_integer(account_id) do
    if entry_allowed?(client_ip),
      do: call_redeem(email, raw_key, account_id),
      else: {:error, :handoff_rate_limited}
  end

  defp call_redeem(email, raw_key, account_id) do
    key_hex = Accounts.encode_session_key(raw_key)

    case Client.redeem(email, key_hex, account_id) do
      {:ok, 200,
       %{
         "account" => %{"id" => ^account_id, "email" => live_email} = account,
         "return_ticket" => ticket
       }}
      when is_binary(live_email) and is_binary(ticket) ->
        admit(account_id, live_email, account["email_verified"] == true, key_hex, ticket)

      {:ok, 200, body} ->
        Logger.warning(
          "[Handoff] redeem: unexpected answer for account #{account_id}: #{inspect(Map.keys(body))}"
        )

        {:error, :handoff_bad_answer}

      {:ok, 403, %{"standing" => "banned"}} ->
        {:error, :account_banned}

      {:ok, 403, %{"standing" => "suspended"} = body} ->
        {:error, {:account_suspended, body["days"]}}

      # Live's entry gate: the account lacks this realm's required permission on live.
      {:ok, 403, %{"standing" => "not_permitted"}} ->
        {:error, :not_permitted}

      {:ok, 404, _} ->
        {:error, :invalid_session}

      {:ok, 410, _} ->
        {:error, :account_deleted}

      {:ok, status, _} ->
        Logger.warning("[Handoff] redeem: live answered #{status} for account #{account_id}")
        {:error, {:handoff_status, status}}

      {:error, reason} ->
        Logger.warning("[Handoff] redeem: live unreachable: #{inspect(reason)}")
        {:error, :handoff_unavailable}
    end
  end

  defp admit(account_id, email, verified?, key_hex, ticket) do
    with {:ok, account} <-
           Accounts.upsert_handoff_account(%{
             id: account_id,
             email: email,
             email_verified: verified?
           }),
         # A ban set on this test world (local, gone at the next wipe) holds here too.
         :ok <- Accounts.check_suspension(account),
         {:ok, account} <- Accounts.update_session_key(account, key_hex) do
      :ets.insert(@tickets, {account_id, ticket})
      Logger.info("[Handoff] account #{account_id} entered from live")
      # A test world's ready-made characters, before the character list is asked for.
      BezgelorProtocol.StarterCharacters.on_arrival(account_id)
      {:ok, account}
    end
  end

  @doc """
  Sends a player back to live: returns live's realm (a `BezgelorDb.Schema.Realm` built from
  live's answer, for `ServerNewRealm`) and the raw 16-byte live session key.
  """
  @spec return(non_neg_integer() | nil) :: {:ok, Realm.t(), binary()} | {:error, term()}
  def return(nil), do: {:error, :no_account}

  def return(account_id) do
    with {:ok, ticket} <- ticket(account_id) do
      case Client.return(account_id, ticket) do
        {:ok, 200, %{"session_key" => hex, "realm" => realm}}
        when is_binary(hex) and is_map(realm) ->
          with {:ok, <<_::binary-size(16)>> = raw} <- Base.decode16(hex, case: :mixed),
               {:ok, realm} <- realm_struct(realm) do
            Logger.info("[Handoff] account #{account_id} returns to live")
            {:ok, realm, raw}
          else
            _ -> {:error, :handoff_bad_answer}
          end

        {:ok, status, body} ->
          {:error, {:handoff_status, status, body["standing"] || body["error"]}}

        {:error, reason} ->
          {:error, {:handoff_unavailable, reason}}
      end
    end
  end

  defp ticket(account_id) do
    case :ets.whereis(@tickets) != :undefined and :ets.lookup(@tickets, account_id) do
      [{^account_id, ticket}] -> {:ok, ticket}
      _ -> {:error, :no_return_ticket}
    end
  end

  @doc false
  # The realm in live's answers (`hello`, `return`) as a realm row (not stored).
  @spec realm_struct(map()) :: {:ok, Realm.t()} | {:error, :bad_realm}
  def realm_struct(%{"id" => id, "name" => name, "address" => address, "port" => port} = realm)
      when is_integer(id) and is_binary(name) and is_binary(address) and is_integer(port) do
    {:ok,
     %Realm{
       id: id,
       name: name,
       address: address,
       port: port,
       flags: if(is_integer(realm["flags"]), do: realm["flags"], else: 0),
       type: if(realm["type"] == "pvp", do: :pvp, else: :pve),
       note_text_id: 0,
       online: true
     }}
  end

  def realm_struct(_), do: {:error, :bad_realm}
end
