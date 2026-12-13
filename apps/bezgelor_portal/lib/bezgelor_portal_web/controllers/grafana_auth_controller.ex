defmodule BezgelorPortalWeb.GrafanaAuthController do
  @moduledoc """
  Grafana in the admin area, signed in with the portal account (docs/observability.md, "Grafana in
  the admin area").

  The web server in front of the portal (Caddy, the Grafana block of `deploy/caddy-site.tmpl`)
  asks this action, before each request under `/admin/grafana/`, whether the request's session may
  see Grafana (`forward_auth`), and passes the request on to Grafana only on a 2xx answer, with
  the `X-Webauth-*` headers of that answer copied onto it. Grafana trusts those headers
  (`[auth.proxy]`) and signs the account in, creating its Grafana user the first time.

  The rule is the admin pages' own (`BezgelorPortalWeb.AdminAccess.check/2`, as
  `on_mount({:require_permission, "server.view_metrics"}, ...)` applies it):

    * allowed: 200 with `X-Webauth-User` (`account-<id>`: the account id never changes, while the
      email address can), `X-Webauth-Email` and `X-Webauth-Role` (`Admin` with
      `server.manage_monitoring`, otherwise `Viewer`);
    * no session, or one that no longer works: a redirect to the sign-in page, which brings the
      visitor back to the Grafana page after signing in (`BezgelorPortalWeb.AuthController`);
    * signed in but not allowed: 403, without headers.

  Every answer says `Cache-Control: no-store`.
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorDb.Authorization
  alias BezgelorPortalWeb.{AdminAccess, AuthController}

  @view_key "server.view_metrics"
  @admin_key "server.manage_monitoring"

  # Declared keys only (BezgelorDb.Authorization.Registry): a typo fails the compile.
  for key <- [@view_key, @admin_key], do: BezgelorDb.Authorization.Registry.fetch!(key)

  # Where Caddy serves Grafana (deploy/caddy-site.tmpl): the sign-in page brings the visitor back
  # to the page they asked for when it is under this path, otherwise to its start.
  @grafana_prefix "/admin/grafana"

  @doc "The answer to Caddy's `forward_auth` request."
  def show(conn, _params) do
    conn = put_resp_header(conn, "cache-control", "no-store")
    account = conn.assigns[:current_account]

    case AdminAccess.check(account, @view_key) do
      :ok ->
        conn
        |> put_resp_header("x-webauth-user", login(account))
        |> put_resp_header("x-webauth-email", account.email)
        |> put_resp_header("x-webauth-role", role(account))
        |> send_resp(200, "")

      {:error, :not_signed_in} ->
        conn
        |> AuthController.put_return_to(return_path(conn))
        |> redirect(to: ~p"/login")

      {:error, _refusal} ->
        send_resp(conn, 403, "")
    end
  end

  @doc "The Grafana login name of an account: from its id, which never changes."
  @spec login(BezgelorDb.Schema.Account.t()) :: String.t()
  def login(account), do: "account-#{account.id}"

  defp role(account) do
    if Authorization.has_permission?(account, @admin_key), do: "Admin", else: "Viewer"
  end

  # The page the visitor asked for (Caddy's X-Forwarded-Uri) when it is a Grafana page, otherwise
  # Grafana's start page.
  defp return_path(conn) do
    case get_req_header(conn, "x-forwarded-uri") do
      [uri | _] ->
        if grafana_path?(uri), do: uri, else: @grafana_prefix <> "/"

      [] ->
        @grafana_prefix <> "/"
    end
  end

  defp grafana_path?(uri) do
    (uri == @grafana_prefix or String.starts_with?(uri, @grafana_prefix <> "/")) and
      AuthController.local_path?(uri)
  end
end
