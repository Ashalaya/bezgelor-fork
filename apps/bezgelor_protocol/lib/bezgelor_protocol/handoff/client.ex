defmodule BezgelorProtocol.Handoff.Client do
  @moduledoc """
  The test world's side of the handoff contract (`BezgelorProtocol.Handoff`): the signed calls
  to live. Every call is short and never retried: 3 seconds to connect and 3 to answer, so a
  slow or stopped live cannot hold a player's connection on the test world for long.

  Returns `{:ok, status, body}` (the body decoded from JSON, or `%{}`) for any HTTP answer and
  `{:error, reason}` when live could not be reached.

  `config :bezgelor_protocol, :handoff, req_options: [...]` adds options to every request
  (tests route the calls to a plug with `plug: ...`).
  """

  alias BezgelorProtocol.Handoff

  require Logger

  @timeout_ms 3_000

  @type result :: {:ok, non_neg_integer(), map()} | {:error, term()}

  @doc "`GET hello`: live's contract versions and its realm."
  @spec hello() :: result()
  def hello, do: call("GET", "hello", nil)

  @doc "`POST redeem`: spends the session key live issued for the switch to this realm."
  @spec redeem(String.t(), String.t(), non_neg_integer()) :: result()
  def redeem(email, session_key_hex, account_id) do
    call("POST", "redeem", %{email: email, session_key: session_key_hex, account_id: account_id})
  end

  @doc "`POST return`: a live session key for the switch back, against the return ticket."
  @spec return(non_neg_integer(), String.t()) :: result()
  def return(account_id, ticket),
    do: call("POST", "return", %{account_id: account_id, return_ticket: ticket})

  @doc "`POST standing`: live's standing of up to 500 accounts."
  @spec standing([non_neg_integer()]) :: result()
  def standing(account_ids), do: call("POST", "standing", %{account_ids: account_ids})

  defp call(method, name, payload) do
    with secret when is_binary(secret) <- Handoff.secret() || {:error, :not_configured},
         url when is_binary(url) <- Handoff.url() || {:error, :not_configured} do
      path = Handoff.path(name)
      body = if payload, do: Jason.encode!(payload), else: ""
      headers = Handoff.headers(secret, BezgelorCore.Realm.id(), method, path, body)

      options =
        [
          method: if(method == "GET", do: :get, else: :post),
          base_url: url,
          url: path,
          headers: [{"content-type", "application/json"} | headers],
          retry: false,
          redirect: false,
          decode_body: false,
          receive_timeout: @timeout_ms,
          connect_options: [timeout: @timeout_ms]
        ]
        |> then(fn opts -> if payload, do: Keyword.put(opts, :body, body), else: opts end)
        |> Keyword.merge(Keyword.get(Handoff.config(), :req_options, []))

      case Req.request(options) do
        {:ok, %Req.Response{status: status, body: resp_body}} ->
          {:ok, status, decode(resp_body)}

        {:error, exception} ->
          {:error, {:unreachable, Exception.message(exception)}}
      end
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
