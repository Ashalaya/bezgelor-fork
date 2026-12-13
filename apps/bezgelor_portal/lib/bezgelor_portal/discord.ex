defmodule BezgelorPortal.Discord do
  @moduledoc """
  The portal's side of Discord account linking (issue #2048, docs/design/discord-link.md): the
  OAuth2 authorization-code flow with PKCE and the scope `identify`, done by hand with Req.

  Discord's documentation (https://docs.discord.com/developers/topics/oauth2 and
  https://docs.discord.com/developers/resources/user):

    * The browser is sent to `https://discord.com/oauth2/authorize` with `response_type=code`,
      `client_id`, `scope`, `state`, `redirect_uri` and the PKCE `code_challenge` (S256, the only
      method in `https://discord.com/.well-known/oauth-authorization-server`).
    * The code is exchanged at `POST https://discord.com/api/v10/oauth2/token`, form encoded
      (JSON is refused), with HTTP Basic client authentication, `grant_type=authorization_code`,
      `code`, `redirect_uri` and `code_verifier`.
    * `GET /users/@me` with the bearer token and the `identify` scope returns the user: `id` (a
      snowflake, always a string), `username`.
    * The token is then revoked at `POST /oauth2/token/revoke`. Nothing of it is stored.

  Configured by `config :bezgelor_portal, :discord_oauth, client_id: ..., client_secret: ...`,
  set from `DISCORD_CLIENT_ID` and `DISCORD_CLIENT_SECRET` (`config/runtime.exs`): the client id
  and secret of the community bot's Discord application. Without both, `configured?/0` is false,
  the settings page shows no Discord section and the link routes are 404. `req_options: [...]`
  adds options to every request (tests route the calls to a fake with `adapter: ...`).

  Every call is short and never retried (5 seconds to connect and 5 to answer).
  """

  require Logger

  @authorize_url "https://discord.com/oauth2/authorize"
  @api "https://discord.com/api/v10"
  @scope "identify"
  @timeout_ms 5_000

  @type user :: %{id: String.t(), username: String.t() | nil}

  @doc "True when the Discord application's client id and secret are set."
  @spec configured?() :: boolean()
  def configured? do
    config = config()
    present?(config[:client_id]) and present?(config[:client_secret])
  end

  defp present?(value), do: is_binary(value) and value != ""

  defp config, do: Application.get_env(:bezgelor_portal, :discord_oauth, [])

  @doc """
  The address Discord sends the browser back to: the portal's own `/settings/discord/callback`
  on the host it is served from (`PHX_HOST`). It must be listed under the application's OAuth2
  Redirects.
  """
  @spec redirect_uri() :: String.t()
  def redirect_uri, do: BezgelorPortalWeb.Endpoint.url() <> "/settings/discord/callback"

  @doc "A random `state` or PKCE verifier: 32 bytes, URL-safe Base64 (43 characters)."
  @spec random_token() :: String.t()
  def random_token, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  @doc "The PKCE S256 challenge of a verifier (RFC 7636)."
  @spec challenge(String.t()) :: String.t()
  def challenge(verifier),
    do: Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)

  @doc "Discord's authorization page for this application, with the state and the challenge."
  @spec authorize_url(String.t(), String.t()) :: String.t()
  def authorize_url(state, verifier) do
    query =
      URI.encode_query(
        %{
          "response_type" => "code",
          "client_id" => config()[:client_id],
          "scope" => @scope,
          "state" => state,
          "redirect_uri" => redirect_uri(),
          "code_challenge" => challenge(verifier),
          "code_challenge_method" => "S256",
          "prompt" => "consent"
        },
        :rfc3986
      )

    @authorize_url <> "?" <> query
  end

  @doc """
  Exchange the code for a token, read the Discord user with it, and revoke it.

  `{:error, reason}` when Discord refuses the code or the verifier, or cannot be reached; the
  reason is for the log, never for the page.
  """
  @spec fetch_user(String.t(), String.t()) :: {:ok, user()} | {:error, term()}
  def fetch_user(code, verifier) when is_binary(code) and is_binary(verifier) do
    with {:ok, token} <- exchange(code, verifier) do
      result = me(token)
      revoke(token)
      result
    end
  end

  defp exchange(code, verifier) do
    form = [
      grant_type: "authorization_code",
      code: code,
      redirect_uri: redirect_uri(),
      code_verifier: verifier
    ]

    case request(:post, "/oauth2/token", form: form, auth: client_auth()) do
      {:ok, 200, %{"access_token" => token}} when is_binary(token) -> {:ok, token}
      {:ok, status, body} -> {:error, {:token, status, body["error"]}}
      {:error, _} = error -> error
    end
  end

  defp me(token) do
    case request(:get, "/users/@me", auth: {:bearer, token}) do
      {:ok, 200, %{"id" => id} = user} when is_binary(id) ->
        {:ok, %{id: id, username: user["username"]}}

      {:ok, status, _body} ->
        {:error, {:me, status}}

      {:error, _} = error ->
        error
    end
  end

  # Best effort: the token expires on its own if Discord does not answer.
  defp revoke(token) do
    form = [token: token, token_type_hint: "access_token"]

    case request(:post, "/oauth2/token/revoke", form: form, auth: client_auth()) do
      {:ok, 200, _} -> :ok
      other -> Logger.info("[Discord] token revocation not confirmed: #{inspect(elem(other, 1))}")
    end
  end

  defp client_auth, do: {:basic, "#{config()[:client_id]}:#{config()[:client_secret]}"}

  defp request(method, path, opts) do
    options =
      [
        method: method,
        url: @api <> path,
        headers: [{"user-agent", "DiscordBot (#{BezgelorPortalWeb.Endpoint.url()}, 1.0)"}],
        retry: false,
        redirect: false,
        decode_body: false,
        receive_timeout: @timeout_ms,
        connect_options: [timeout: @timeout_ms]
      ]
      |> Keyword.merge(opts)
      |> Keyword.merge(Keyword.get(config(), :req_options, []))

    case Req.request(options) do
      {:ok, %Req.Response{status: status, body: body}} -> {:ok, status, decode(body)}
      {:error, exception} -> {:error, {:unreachable, Exception.message(exception)}}
    end
  end

  defp decode(body) when is_binary(body) and body != "" do
    case Jason.decode(body) do
      {:ok, map} when is_map(map) -> map
      _ -> %{}
    end
  end

  defp decode(_), do: %{}
end
