defmodule BezgelorApi.AdminApiTest do
  @moduledoc """
  The admin API (`BezgelorApi.Admin.Router`): off without its settings (no listener, 404),
  loopback only, the bearer token, the rate limit, and each call's answers.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Plug.Test
  import Plug.Conn

  alias BezgelorApi.Admin.Router
  alias BezgelorDb.Characters

  @token String.duplicate("t0ken-", 7)
  @opts Router.init([])

  setup do
    saved = Application.fetch_env(:bezgelor_api, :admin)
    {account, character} = account_with_character()
    Application.put_env(:bezgelor_api, :admin, token: @token, account_id: account.id, port: 4004)
    # Each test has its own rate-limit budget.
    Hammer.delete_buckets("admin_api")

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:bezgelor_api, :admin, value)
        :error -> Application.delete_env(:bezgelor_api, :admin)
      end
    end)

    {:ok, account: account, character: character}
  end

  defp call(method, path, body \\ nil, opts \\ []) do
    conn =
      conn(method, path, body && Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> then(&%{&1 | remote_ip: Keyword.get(opts, :ip, {127, 0, 0, 1})})

    conn =
      case Keyword.get(opts, :token, @token) do
        nil -> conn
        token -> put_req_header(conn, "authorization", "Bearer " <> token)
      end

    conn = Router.call(conn, @opts)
    {conn.status, Jason.decode!(conn.resp_body)}
  end

  describe "off and refused" do
    test "without a token or an account there is no listener and nothing answers" do
      for settings <- [[], [token: @token], [account_id: 1], [token: "short", account_id: 1]] do
        Application.put_env(:bezgelor_api, :admin, settings)
        refute BezgelorApi.Admin.enabled?()
        assert BezgelorApi.Application.admin_children() == []
        assert {404, _} = call(:post, "/admin/v1/rescue", %{"character" => "x"})
      end
    end

    test "with the settings the listener is on 127.0.0.1 only" do
      assert [{Plug.Cowboy, opts}] = BezgelorApi.Application.admin_children()
      assert opts[:options][:ip] == {127, 0, 0, 1}
      assert opts[:options][:port] == 4004
    end

    test "a peer that is not loopback gets 404, a wrong or missing token 401" do
      assert {404, _} = call(:post, "/admin/v1/rescue", %{"character" => "x"}, ip: {10, 0, 0, 5})

      assert {401, %{"error" => "unauthorized"}} =
               call(:post, "/admin/v1/rescue", %{}, token: "nope")

      assert {401, _} = call(:post, "/admin/v1/rescue", %{}, token: nil)
      assert {401, _} = call(:post, "/admin/v1/rescue", %{}, token: String.reverse(@token))
    end

    test "more than 30 requests a minute are refused, wrong tokens included" do
      for _ <- 1..30, do: call(:get, "/admin/v1/nothing", nil, token: "nope")
      assert {429, _} = call(:post, "/admin/v1/rescue", %{"character" => "x"})
    end

    test "unknown paths and bad bodies" do
      assert {404, _} = call(:post, "/admin/v1/eval", %{"code" => "1"})

      conn =
        conn(:post, "/admin/v1/rescue", "[1,2]")
        |> put_req_header("authorization", "Bearer " <> @token)
        |> Router.call(@opts)

      assert conn.status == 400
    end
  end

  describe "calls" do
    test "rescue moves an offline character and audits it under the configured account",
         %{account: account, character: character} do
      assert {200, %{"ok" => true, "online" => false, "via" => via, "character_id" => id}} =
               call(:post, "/admin/v1/rescue", %{
                 "character" => character.name,
                 "reason" => "stuck"
               })

      assert id == character.id
      assert via in ["bind_point", "capital", "start"]

      [entry] = BezgelorDb.Repo.all(BezgelorDb.Schema.AdminAuditLog)
      assert entry.admin_account_id == account.id
      assert entry.action == "character.teleport"
      assert Characters.get_character(character.id).world_id > 0
    end

    test "missing or wrong fields are 422, an unknown character 404" do
      assert {422, %{"error" => "missing character"}} = call(:post, "/admin/v1/rescue", %{})

      assert {422, %{"error" => "invalid character"}} =
               call(:post, "/admin/v1/rescue", %{"character" => 5})

      assert {404, %{"error" => "no_such_character"}} =
               call(:post, "/admin/v1/rescue", %{"character" => "Nobodyxyz"})

      assert {422, %{"error" => "missing item_id"}} =
               call(:post, "/admin/v1/give-item", %{"character" => "x"})

      assert {422, %{"error" => "invalid count"}} =
               call(:post, "/admin/v1/give-item", %{
                 "character" => "x",
                 "item_id" => 1,
                 "count" => -1
               })

      assert {422, %{"error" => "missing log_id"}} = call(:post, "/admin/v1/restore-mail", %{})
    end

    test "removed mail is listed by character name", %{character: character} do
      assert {200, %{"ok" => true, "mails" => [], "character_id" => id}} =
               call(
                 :get,
                 "/admin/v1/removed-mail?character=" <> URI.encode_www_form(character.name)
               )

      assert id == character.id
      assert {404, _} = call(:post, "/admin/v1/restore-mail", %{"log_id" => 999_999_999})
    end
  end
end
