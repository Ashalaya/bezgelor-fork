defmodule BezgelorProtocol.Handoff do
  @moduledoc """
  The realm handoff contract, version 1: how a disposable test world accepts the players of a
  live realm with one login (docs/design/test-world.md).

  Two roles, each off unless configured, and both off by default:

    * **live** (`serving?/0`): runs the login and realm servers and answers the test world's
      calls on a private listener (`BezgelorApi.Handoff.Router`). Needs `secret` and `realms`
      (the realm ids allowed to call).
    * **test world** (`client?/0`): runs only a world server and calls live
      (`BezgelorProtocol.Handoff.Client`). Needs `secret` and `url`.

  Calls are made only from the test world to live, never the other way. Each carries
  `x-handoff-realm` (the caller's realm id), `x-handoff-ts` (Unix seconds) and
  `x-handoff-sig`, the lower-case hex HMAC-SHA256 of `METHOD \\n path \\n realm \\n ts \\n body`
  under the shared secret (`signature/6`). Within v1 only additions are allowed: new optional fields and
  new calls; both sides ignore fields they do not know.

  Configuration (`config/runtime.exs` reads the environment):

      config :bezgelor_protocol, :handoff,
        secret: "...",                      # REALM_HANDOFF_SECRET, at least 32 bytes
        # live:
        realms: [2],                        # HANDOFF_REALMS
        listen: {{127, 0, 0, 1}, 4003},     # HANDOFF_LISTEN
        # test world:
        url: "http://127.0.0.1:4003"        # HANDOFF_URL
  """

  @version 1
  @path_prefix "/internal/handoff/v1/"
  @max_skew_seconds 60
  @min_secret_bytes 32

  @doc "The contract version this build speaks."
  @spec version() :: pos_integer()
  def version, do: @version

  @doc "The path of a call (`\"redeem\"` is `/internal/handoff/v1/redeem`)."
  @spec path(String.t()) :: String.t()
  def path(call), do: @path_prefix <> call

  @doc "How far a request's timestamp may be from the receiver's clock, in seconds."
  @spec max_skew_seconds() :: pos_integer()
  def max_skew_seconds, do: @max_skew_seconds

  @doc "The handoff settings (`config :bezgelor_protocol, :handoff`), a keyword list."
  @spec config() :: keyword()
  def config do
    case Application.get_env(:bezgelor_protocol, :handoff) do
      list when is_list(list) -> list
      _ -> []
    end
  end

  @doc "The shared secret, or nil when none (or one shorter than 32 bytes) is configured."
  @spec secret() :: binary() | nil
  def secret do
    case config()[:secret] do
      s when is_binary(s) and byte_size(s) >= @min_secret_bytes -> s
      _ -> nil
    end
  end

  @doc "The minimum length of the shared secret, in bytes."
  @spec min_secret_bytes() :: pos_integer()
  def min_secret_bytes, do: @min_secret_bytes

  @doc "Live: the realm ids allowed to call."
  @spec trusted_realms() :: [pos_integer()]
  def trusted_realms, do: config() |> Keyword.get(:realms, []) |> List.wrap()

  @doc "Live: whether this node answers the handoff calls (a secret and at least one realm)."
  @spec serving?() :: boolean()
  def serving?, do: secret() != nil and trusted_realms() != []

  @doc "Test world: live's handoff address (`http://host:port`), or nil."
  @spec url() :: String.t() | nil
  def url do
    case config()[:url] do
      url when is_binary(url) and url != "" -> url
      _ -> nil
    end
  end

  @doc "Test world: whether this node takes live's players (a secret and live's address)."
  @spec client?() :: boolean()
  def client?, do: secret() != nil and url() != nil

  # --- Live's realm, as learned from `hello` (test world) ------------------------------------

  @home_key {__MODULE__, :home_realm}

  @doc "Test world: live's realm (`%{id, name, address, port, flags, type}`) after a `hello`."
  @spec home_realm() :: map() | nil
  def home_realm, do: :persistent_term.get(@home_key, nil)

  @doc false
  @spec put_home_realm(map() | nil) :: :ok
  def put_home_realm(nil) do
    :persistent_term.erase(@home_key)
    :ok
  end

  def put_home_realm(realm) when is_map(realm), do: :persistent_term.put(@home_key, realm)

  @doc "Test world: whether `realm_id` is live's realm (a switch to it goes through `return`)."
  @spec home_realm?(integer()) :: boolean()
  def home_realm?(realm_id) do
    case home_realm() do
      %{id: ^realm_id} -> client?()
      _ -> false
    end
  end

  # --- Signatures ---------------------------------------------------------------------------

  @doc """
  The signature of a request: lower-case hex HMAC-SHA256 of
  `METHOD\\npath\\nrealm_id\\nts\\nbody`.
  """
  @spec signature(binary(), String.t(), String.t(), integer(), integer(), binary()) :: String.t()
  def signature(secret, method, path, realm_id, ts, body) do
    message = [String.upcase(method), ?\n, path, ?\n, to_string(realm_id), ?\n, to_string(ts), ?\n, body]
    :crypto.mac(:hmac, :sha256, secret, message) |> Base.encode16(case: :lower)
  end

  @doc "The three headers a call carries."
  @spec headers(binary(), pos_integer(), String.t(), String.t(), binary(), integer()) :: [
          {String.t(), String.t()}
        ]
  def headers(secret, realm_id, method, path, body, now \\ System.os_time(:second)) do
    [
      {"x-handoff-realm", Integer.to_string(realm_id)},
      {"x-handoff-ts", Integer.to_string(now)},
      {"x-handoff-sig", signature(secret, method, path, realm_id, now, body)}
    ]
  end

  @doc """
  Checks a request's timestamp and signature (`realm_id` is the caller's, from its header). The
  comparison is constant-time. Errors: `:bad_timestamp` (missing, not a number, or more than
  `max_skew_seconds/0` off) and `:bad_signature`.
  """
  @spec verify(binary(), String.t(), String.t(), integer(), String.t() | nil, String.t() | nil, binary(), integer()) ::
          :ok | {:error, :bad_timestamp | :bad_signature}
  def verify(secret, method, path, realm_id, ts, sig, body, now \\ System.os_time(:second)) do
    with {:ok, ts} <- parse_ts(ts),
         true <- abs(now - ts) <= @max_skew_seconds || {:error, :bad_timestamp},
         true <- (is_binary(sig) and byte_size(sig) == 64) || {:error, :bad_signature},
         expected = signature(secret, method, path, realm_id, ts, body),
         true <- :crypto.hash_equals(expected, String.downcase(sig)) || {:error, :bad_signature} do
      :ok
    end
  end

  defp parse_ts(ts) when is_binary(ts) do
    case Integer.parse(ts) do
      {n, ""} -> {:ok, n}
      _ -> {:error, :bad_timestamp}
    end
  end

  defp parse_ts(_), do: {:error, :bad_timestamp}
end
