defmodule BezgelorPortalWeb.BotKeysLiveTest do
  @moduledoc "Settings, Bot Programs: a person makes, renews and revokes the keys of their own programs."
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.{Accounts, Authorization, BotKeys}

  defp person(role) do
    Authorization.Sync.run()

    {:ok, account} =
      Accounts.create_account("bots#{System.unique_integer([:positive])}@test.local", "password")

    if role,
      do: {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role))

    account
  end

  defp open(account),
    do:
      live(init_test_session(build_conn(), %{current_account_id: account.id}), ~p"/settings/bots")

  defp realm, do: BezgelorCore.Realm.id()

  defp make(view, name, days),
    do: view |> form("#new-key-form", key: %{name: name, days: days}) |> render_submit()

  test "a key is shown once, and works" do
    me = person("Bot User")
    {:ok, view, html} = open(me)
    refute html =~ "not-allowed"
    html = make(view, "my hunter", 30)
    assert [key] = Regex.run(~r/blk_[\w-]{43}/, html)
    assert {:ok, row} = BotKeys.verify(key, realm())
    assert row.account_id == me.id
    assert DateTime.diff(row.expires_at, DateTime.utc_now(), :day) in 29..30

    {:ok, _view, html} = open(me)
    refute html =~ key
    assert html =~ "my hunter"
  end

  test "revoking ends the key" do
    me = person("Bot User")
    {:ok, row, key} = BotKeys.issue(me.id, realm(), "old")
    {:ok, view, _} = open(me)
    assert view |> element("#key-#{row.id} button", "Revoke") |> render_click() =~ "Revoked"
    assert :error = BotKeys.verify(key, realm())
  end

  test "without the role there is no form, and an event sent by hand makes nothing" do
    me = person(nil)
    {:ok, view, html} = open(me)
    assert html =~ "Your account may not run bots"
    refute has_element?(view, "#new-key-form")
    render_hook(view, "issue", %{"key" => %{"name" => "x", "days" => "30"}})
    assert BotKeys.list(me.id, realm()) == []
  end

  test "another person's key cannot be renewed or revoked" do
    {:ok, row, key} = BotKeys.issue(person("Bot User").id, realm(), "theirs")
    {:ok, view, html} = open(person("Bot User"))
    refute html =~ "theirs"
    render_hook(view, "revoke", %{"id" => to_string(row.id)})
    render_hook(view, "renew", %{"id" => to_string(row.id)})
    assert {:ok, again} = BotKeys.verify(key, realm())
    assert again.expires_at == row.expires_at
  end

  test "a wrong name or time is said" do
    {:ok, view, _} = open(person("Bot User"))

    assert render_hook(view, "issue", %{"key" => %{"name" => " ", "days" => "30"}}) =~
             "Give the program a name"

    assert render_hook(view, "issue", %{"key" => %{"name" => "x", "days" => "9999"}}) =~
             "1 to 365 days"

    assert render_hook(view, "issue", %{"key" => %{"name" => "x", "days" => "many"}}) =~
             "1 to 365 days"
  end

  test "signed out, it is not there" do
    assert {:error, {:redirect, %{to: "/login" <> _}}} = live(build_conn(), ~p"/settings/bots")
  end
end
