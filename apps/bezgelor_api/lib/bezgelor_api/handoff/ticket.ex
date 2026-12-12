defmodule BezgelorApi.Handoff.Ticket do
  @moduledoc """
  Live's return ticket: what lets a test world ask for a live session key for one account
  (`POST return`). Stateless (live stores nothing): `base64url(1, account_id, realm_id,
  issued_at, HMAC-SHA256(key, those fields))`, valid #{div(86_400, 3600)} hours, and only for the
  realm that redeemed the account's key.

  A compromised test world could therefore mint live sessions only for accounts that crossed to
  it in the last day, never for any other account. The key is live's alone (`key/0`): the test
  world never sees it.
  """

  @ttl_seconds 86_400
  @version 1

  @doc "How long a ticket is valid, in seconds."
  @spec ttl_seconds() :: pos_integer()
  def ttl_seconds, do: @ttl_seconds

  @doc "A ticket for `account_id`, usable by `realm_id`."
  @spec mint(non_neg_integer(), non_neg_integer(), integer()) :: String.t()
  def mint(account_id, realm_id, now \\ System.os_time(:second)) do
    payload = <<@version, account_id::32, realm_id::32, now::64>>
    Base.url_encode64(payload <> mac(payload), padding: false)
  end

  @doc "Checks a ticket for `account_id` presented by `realm_id`."
  @spec verify(term(), integer(), integer(), integer()) ::
          :ok | {:error, :malformed | :forged | :wrong_account | :expired}
  def verify(ticket, account_id, realm_id, now \\ System.os_time(:second))

  def verify(ticket, account_id, realm_id, now)
      when is_binary(ticket) and byte_size(ticket) <= 128 do
    with {:ok, <<@version, aid::32, rid::32, issued::64, mac::binary-size(32)>>} <-
           Base.url_decode64(ticket, padding: false) |> malformed(),
         payload = <<@version, aid::32, rid::32, issued::64>>,
         true <- :crypto.hash_equals(mac(payload), mac) || {:error, :forged},
         true <- (aid == account_id and rid == realm_id) || {:error, :wrong_account},
         true <- (issued <= now + 60 and now - issued <= @ttl_seconds) || {:error, :expired} do
      :ok
    end
  end

  def verify(_ticket, _account_id, _realm_id, _now), do: {:error, :malformed}

  defp malformed({:ok, <<@version, _::32, _::32, _::64, _::binary-size(32)>>} = ok), do: ok
  defp malformed(_), do: {:error, :malformed}

  defp mac(payload), do: :crypto.mac(:hmac, :sha256, key(), payload)

  @doc """
  The ticket key: `config :bezgelor_protocol, :handoff, ticket_key: ...` (config/runtime.exs
  derives it from `SECRET_KEY_BASE`), or else a random key made once per node start (tickets
  then end with a restart of live, which ends every session anyway).
  """
  @spec key() :: binary()
  def key do
    case BezgelorProtocol.Handoff.config()[:ticket_key] do
      key when is_binary(key) and byte_size(key) >= 32 ->
        key

      _ ->
        case :persistent_term.get({__MODULE__, :key}, nil) do
          nil ->
            key = :crypto.strong_rand_bytes(32)
            :persistent_term.put({__MODULE__, :key}, key)
            key

          key ->
            key
        end
    end
  end
end
