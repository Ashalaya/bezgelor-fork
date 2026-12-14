defmodule BezgelorApi.Admin do
  @moduledoc """
  Settings of the admin API (`BezgelorApi.Admin.Router`):

      config :bezgelor_api, :admin,
        token: "at least 32 characters",   # ADMIN_API_TOKEN
        account_id: 1,                     # ADMIN_API_ACCOUNT_ID: the account the actions are audited under
        port: 4004                         # ADMIN_API_PORT; the address is always 127.0.0.1

  Off (no listener, every request 404) unless both the token and the account id are set.
  """

  @min_token 32

  @doc "The admin API is configured."
  @spec enabled?() :: boolean()
  def enabled? do
    is_binary(token()) and byte_size(token()) >= @min_token and is_integer(account_id()) and
      account_id() > 0
  end

  @doc false
  @spec token() :: String.t() | nil
  def token, do: Keyword.get(config(), :token)

  @doc "The account the actions are audited under."
  @spec account_id() :: integer() | nil
  def account_id, do: Keyword.get(config(), :account_id)

  @doc "The port the listener takes on 127.0.0.1."
  @spec port() :: :inet.port_number()
  def port, do: Keyword.get(config(), :port, 4004)

  defp config, do: Application.get_env(:bezgelor_api, :admin, [])
end
