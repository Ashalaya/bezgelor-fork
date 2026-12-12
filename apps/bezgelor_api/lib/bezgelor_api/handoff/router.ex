defmodule BezgelorApi.Handoff.Router do
  @moduledoc """
  Live's private handoff listener (`BezgelorApi.Handoff`): `/internal/handoff/v1/{hello, redeem,
  return, standing}`. It runs only when `BezgelorProtocol.Handoff.serving?/0` (a shared secret
  and the trusted realm ids are configured), on its own address (`HANDOFF_LISTEN`, loopback by
  default), never on the public website or the health API.

  Every request, before anything else:

    1. **rate limit** by peer address: 50 requests per second, else 429;
    2. **body** at most 64 KB, else 413;
    3. **caller and signature**: `x-handoff-realm` must be a trusted realm id, `x-handoff-ts`
       within 60 seconds of this node's clock and `x-handoff-sig` the HMAC of the request
       (`BezgelorProtocol.Handoff.verify/8`, constant-time; the caller's realm id is signed), else 401 with the same body
       whatever failed; a `POST` whose signature was already used is refused the same way
       (`BezgelorApi.Handoff.Replay`);
    4. the JSON body is decoded (400 when it is not an object).

  The log has one line per request: the call, the caller realm, the status and the account id
  when there is one. Never an email, a session key, a ticket, a signature or the secret.
  """

  use Plug.Router

  alias BezgelorProtocol.Handoff

  require Logger

  @rate_window_ms 1_000
  @rate_limit 50
  @max_body 65_536

  plug(:match)
  plug(:authenticate)
  plug(:dispatch)

  get "/internal/handoff/v1/hello" do
    answer(conn, "hello", &BezgelorApi.Handoff.hello/2)
  end

  post "/internal/handoff/v1/redeem" do
    answer(conn, "redeem", &BezgelorApi.Handoff.redeem/2)
  end

  post "/internal/handoff/v1/return" do
    answer(conn, "return", &BezgelorApi.Handoff.return/2)
  end

  post "/internal/handoff/v1/standing" do
    answer(conn, "standing", &BezgelorApi.Handoff.standing_of/2)
  end

  match _ do
    json(conn, 404, %{error: "not_found"})
  end

  defp answer(conn, call, fun) do
    {status, body} = fun.(conn.assigns.handoff_params, conn.assigns.handoff_realm)

    Logger.info(
      "[Handoff] #{call} from realm #{conn.assigns.handoff_realm}: #{status}" <>
        account_note(conn.assigns.handoff_params)
    )

    json(conn, status, body)
  end

  defp account_note(%{"account_id" => id}) when is_integer(id), do: " (account #{id})"
  defp account_note(%{"account_ids" => ids}) when is_list(ids), do: " (#{length(ids)} accounts)"
  defp account_note(_), do: ""

  # --- The checks every request passes ------------------------------------------------------

  @doc false
  def authenticate(conn, _opts) do
    with :ok <- serving(),
         :ok <- rate_limit(conn),
         {:ok, body, conn} <- read_limited_body(conn),
         {:ok, realm} <- caller(conn),
         :ok <- signature(conn, realm, body),
         {:ok, params} <- decode(body) do
      conn
      |> assign(:handoff_realm, realm)
      |> assign(:handoff_params, params)
    else
      {:refuse, status, reason, conn} -> refuse(conn, status, reason)
      {:refuse, status, reason} -> refuse(conn, status, reason)
    end
  end

  defp serving do
    if Handoff.serving?(), do: :ok, else: {:refuse, 404, :not_serving}
  end

  # One budget per peer address and kind of call: entries (hello, redeem), which junk logins on a
  # test world's port can drive, never use up the sweep's (standing) or the way back's (return).
  defp rate_limit(conn) do
    key =
      "handoff:" <> (conn.remote_ip |> :inet.ntoa() |> to_string()) <> ":" <>
        bucket(conn.request_path)

    case Hammer.check_rate(key, @rate_window_ms, @rate_limit) do
      {:allow, _} -> :ok
      {:deny, _} -> {:refuse, 429, :rate_limited}
      {:error, _} -> :ok
    end
  end

  defp bucket(path) do
    cond do
      String.ends_with?(path, "/standing") -> "sweep"
      String.ends_with?(path, "/return") -> "return"
      true -> "entry"
    end
  end

  defp read_limited_body(conn) do
    case Plug.Conn.read_body(conn, length: @max_body) do
      {:ok, body, conn} -> {:ok, body, conn}
      {:more, _partial, conn} -> {:refuse, 413, :too_large, conn}
      {:error, _} -> {:refuse, 400, :unreadable}
    end
  end

  defp caller(conn) do
    with [value] <- get_req_header(conn, "x-handoff-realm"),
         {id, ""} <- Integer.parse(value),
         true <- id in Handoff.trusted_realms() do
      {:ok, id}
    else
      _ -> {:refuse, 401, :unknown_realm}
    end
  end

  defp signature(conn, realm, body) do
    ts = conn |> get_req_header("x-handoff-ts") |> List.first()
    sig = conn |> get_req_header("x-handoff-sig") |> List.first()

    with :ok <- Handoff.verify(Handoff.secret(), conn.method, conn.request_path, realm, ts, sig, body),
         :ok <- first_use(conn.method, sig) do
      :ok
    else
      {:error, reason} -> {:refuse, 401, reason}
    end
  end

  # A POST changes something (spends a key, issues one): the same signed request works once.
  defp first_use("POST", sig), do: BezgelorApi.Handoff.Replay.first_use(String.downcase(sig))
  defp first_use(_method, _sig), do: :ok

  defp decode(""), do: {:ok, %{}}

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> {:refuse, 400, :bad_json}
    end
  end

  defp refuse(conn, status, reason) do
    # A flood is not logged line by line (the log would amplify it).
    level = if reason == :rate_limited, do: :debug, else: :warning

    Logger.log(
      level,
      "[Handoff] refused #{conn.method} #{conn.request_path} from #{conn.remote_ip |> :inet.ntoa()}: #{reason}"
    )

    body =
      case status do
        401 -> %{error: "unauthorized"}
        404 -> %{error: "not_found"}
        413 -> %{error: "too_large"}
        429 -> %{error: "rate_limited"}
        _ -> %{error: "bad_request"}
      end

    conn |> json(status, body) |> halt()
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
