defmodule BezgelorApi.Admin.Router do
  @moduledoc """
  The admin API: a few game-master actions for operator tools on the same host (the Discord status
  bot's owner-only commands). It runs on its own listener, **always on 127.0.0.1**
  (`ADMIN_API_PORT`, 4004 by default), and only when `BezgelorApi.Admin.enabled?/0`: a token of
  at least 32 characters (`ADMIN_API_TOKEN`) and the account the actions are audited under
  (`ADMIN_API_ACCOUNT_ID`). Without them no listener starts and nothing here answers.

      POST /admin/v1/rescue        {"character": name, "reason": text}
      POST /admin/v1/give-item     {"character": name, "item_id": n, "count": n, "reason": text}
      GET  /admin/v1/removed-mail?character=name
      POST /admin/v1/restore-mail  {"log_id": n, "again": false, "reason": text}

  What each does: `BezgelorWorld.AdminActions`. There is nothing else: no general command, no eval.

  Every request, before anything else:

    1. the peer must be a loopback address, else 404 (the listener binds 127.0.0.1; this holds
       if that ever changes);
    2. rate limit: 30 requests a minute, wrong tokens included, else 429;
    3. `authorization: Bearer <token>`, compared in constant time, else 401 (the same answer
       whatever was wrong);
    4. body at most 16 KB, a JSON object, else 413 or 400.

  Answers are JSON: `{"ok": true, ...}` or `{"ok": false, "error": "<reason>"}` with 422 for
  a refusal, 404 for an unknown character. The log has one line per request: the call and the
  status, never the token, a character name or the reason text.
  """

  use Plug.Router

  alias BezgelorApi.Admin
  alias BezgelorWorld.AdminActions

  require Logger

  @rate_window_ms 60_000
  @rate_limit 30
  @max_body 16_384

  plug(:match)
  plug(:authenticate)
  plug(:dispatch)

  post "/admin/v1/rescue" do
    p = conn.assigns.params

    answer(conn, "rescue", fn actor ->
      with {:ok, name} <- string(p, "character") do
        AdminActions.to_safety(name, reason(p), actor)
      end
    end)
  end

  post "/admin/v1/give-item" do
    p = conn.assigns.params

    answer(conn, "give-item", fn actor ->
      with {:ok, name} <- string(p, "character"),
           {:ok, item_id} <- integer(p, "item_id"),
           {:ok, count} <- integer(p, "count", 1) do
        AdminActions.give_item(name, item_id, count, reason(p), actor)
      end
    end)
  end

  get "/admin/v1/removed-mail" do
    conn = Plug.Conn.fetch_query_params(conn)

    answer(conn, "removed-mail", fn _actor ->
      with {:ok, name} <- string(conn.query_params, "character") do
        AdminActions.removed_mail(name)
      end
    end)
  end

  post "/admin/v1/restore-mail" do
    p = conn.assigns.params

    answer(conn, "restore-mail", fn actor ->
      with {:ok, log_id} <- integer(p, "log_id") do
        AdminActions.restore_mail(log_id, p["again"] == true, reason(p), actor)
      end
    end)
  end

  match _ do
    json(conn, 404, %{ok: false, error: "not_found"})
  end

  # -- answers ---------------------------------------------------------------------------------

  defp answer(conn, call, fun) do
    {status, body} =
      case fun.(%{id: Admin.account_id()}) do
        {:ok, result} -> {200, Map.put(result, :ok, true)}
        {:error, :no_such_character} -> {404, %{ok: false, error: "no_such_character"}}
        {:error, :not_found} -> {404, %{ok: false, error: "not_found"}}
        {:error, reason} -> {422, %{ok: false, error: error_text(reason)}}
      end

    Logger.info("[AdminApi] #{call}: #{status}")
    json(conn, status, body)
  end

  defp error_text({:unknown_item, id}), do: "unknown_item #{id}"
  defp error_text({:invalid_item, _}), do: "invalid_item"
  defp error_text({:missing, key}), do: "missing #{key}"
  defp error_text({:invalid, key}), do: "invalid #{key}"
  defp error_text(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_text(_), do: "refused"

  defp string(params, key) do
    case params[key] do
      value when is_binary(value) and value != "" and byte_size(value) <= 64 -> {:ok, value}
      nil -> {:error, {:missing, key}}
      _ -> {:error, {:invalid, key}}
    end
  end

  defp integer(params, key, default \\ nil) do
    case Map.get(params, key, default) do
      value when is_integer(value) and value > 0 -> {:ok, value}
      nil -> {:error, {:missing, key}}
      _ -> {:error, {:invalid, key}}
    end
  end

  defp reason(params) do
    case params["reason"] do
      text when is_binary(text) -> text
      _ -> ""
    end
  end

  # -- the checks every request passes ---------------------------------------------------------

  @doc false
  def authenticate(conn, _opts) do
    with :ok <- enabled(),
         :ok <- loopback(conn),
         :ok <- rate_limit(),
         :ok <- token(conn),
         {:ok, body, conn} <- read_limited_body(conn),
         {:ok, params} <- decode(body) do
      assign(conn, :params, params)
    else
      {:refuse, status, reason, conn} -> refuse(conn, status, reason)
      {:refuse, status, reason} -> refuse(conn, status, reason)
    end
  end

  defp enabled, do: if(Admin.enabled?(), do: :ok, else: {:refuse, 404, :not_enabled})

  defp loopback(%{remote_ip: {127, _, _, _}}), do: :ok
  defp loopback(%{remote_ip: {0, 0, 0, 0, 0, 0, 0, 1}}), do: :ok
  defp loopback(_conn), do: {:refuse, 404, :not_loopback}

  defp token(conn) do
    with ["Bearer " <> given] <- get_req_header(conn, "authorization"),
         true <- Plug.Crypto.secure_compare(given, Admin.token()) do
      :ok
    else
      _ -> {:refuse, 401, :bad_token}
    end
  end

  defp rate_limit do
    case Hammer.check_rate("admin_api", @rate_window_ms, @rate_limit) do
      {:allow, _} -> :ok
      {:deny, _} -> {:refuse, 429, :rate_limited}
      {:error, _} -> :ok
    end
  end

  defp read_limited_body(conn) do
    case Plug.Conn.read_body(conn, length: @max_body) do
      {:ok, body, conn} -> {:ok, body, conn}
      {:more, _partial, conn} -> {:refuse, 413, :too_large, conn}
      {:error, _} -> {:refuse, 400, :unreadable}
    end
  end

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
    Logger.log(level, "[AdminApi] refused #{conn.method} #{conn.request_path}: #{reason}")

    error =
      case status do
        401 -> "unauthorized"
        404 -> "not_found"
        413 -> "too_large"
        429 -> "rate_limited"
        _ -> "bad_request"
      end

    conn |> json(status, %{ok: false, error: error}) |> halt()
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
