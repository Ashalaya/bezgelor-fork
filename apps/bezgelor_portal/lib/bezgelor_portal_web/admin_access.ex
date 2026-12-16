defmodule BezgelorPortalWeb.AdminAccess do
  @moduledoc """
  The one rule for entering the admin area (docs/design/roles-and-permissions.md), used by the
  LiveView hooks (`BezgelorPortalWeb.Live.Hooks`, `:require_admin` and
  `{:require_permission, key}`) and by the controllers that guard something outside LiveView
  (`BezgelorPortalWeb.GrafanaAuthController`), so the two cannot drift apart.

  The account is the one the session may act as (`BezgelorPortal.Auth.open_account/3`): nil when
  there is none, or it is closed, banned or suspended, or its password was reset or changed since
  the session was made, or the session is older than its maximum age. Such an account is
  `:not_signed_in` here. Then it must hold a staff permission, have two-factor authentication on,
  and hold `key` when one is given.
  """

  alias BezgelorDb.Authorization
  alias BezgelorDb.Authorization.Registry
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.TOTP

  @type refusal ::
          :not_signed_in | :not_staff | :totp_required | {:missing_permission, String.t()}

  @doc """
  `:ok` when `account` may open an admin page that needs `key` (nil: any admin page that needs no
  key of its own), or the first reason it may not.
  """
  @spec check(Account.t() | nil, String.t() | nil) :: :ok | {:error, refusal()}
  def check(account, key \\ nil)

  def check(nil, _key), do: {:error, :not_signed_in}

  def check(%Account{} = account, key) do
    cond do
      not staff?(account) ->
        {:error, :not_staff}

      not TOTP.enabled?(account) ->
        {:error, :totp_required}

      key != nil and not Authorization.has_permission?(account, key) ->
        {:error, {:missing_permission, key}}

      true ->
        :ok
    end
  end

  @doc """
  Whether the account holds any staff permission (every declared key but the account entitlements
  and the tester tools): that opens the admin panel, and each page then needs its own key
  (`BezgelorPortalWeb.AdminPages`).
  """
  @spec staff?(Account.t()) :: boolean()
  def staff?(%Account{} = account),
    do: Authorization.has_any_permission?(account, Registry.staff_keys())
end
