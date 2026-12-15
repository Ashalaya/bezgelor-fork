defmodule BezgelorPortalWeb.BotTokensLiveTest do
  @moduledoc "Settings, Bot Programs: a person makes, renews and revokes the tokens of their own programs."
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias Bezgelor.Events.{Event, Taxonomy}
  alias Bezgelor.Events.Sink.Postgres
  alias BezgelorDb.{Accounts, Authorization, Bots, BotTokens}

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

  defp make(view, name),
    do: view |> form("#new-token-form", token: %{name: name}) |> render_submit()

  test "a token is shown once, and works" do
    me = person("Bot User")
    {:ok, view, html} = open(me)
    refute html =~ "not-allowed"
    html = make(view, "my hunter")
    assert [token] = Regex.run(~r/blt_[\w-]{43}/, html)
    assert {:ok, row} = BotTokens.verify(token, realm())
    assert row.account_id == me.id
    assert DateTime.diff(row.expires_at, DateTime.utc_now(), :day) in 29..30

    {:ok, _view, html} = open(me)
    refute html =~ token
    assert html =~ "my hunter"
  end

  test "revoking ends the token" do
    me = person("Bot User")
    {:ok, row, token} = BotTokens.issue(me.id, realm(), "old")
    {:ok, view, _} = open(me)
    assert view |> element("#token-#{row.id} button", "Revoke") |> render_click() =~ "Revoked"
    assert :error = BotTokens.verify(token, realm())
  end

  test "without the role there is no form, and an event sent by hand makes nothing" do
    me = person(nil)
    {:ok, view, html} = open(me)
    assert html =~ "Your account may not run bots"
    refute has_element?(view, "#new-token-form")
    render_hook(view, "issue", %{"token" => %{"name" => "x"}})
    assert BotTokens.list(me.id, realm()) == []
  end

  test "another person's token cannot be renewed or revoked" do
    {:ok, row, token} = BotTokens.issue(person("Bot User").id, realm(), "theirs")
    {:ok, view, html} = open(person("Bot User"))
    refute html =~ "theirs"
    render_hook(view, "revoke", %{"id" => to_string(row.id)})
    render_hook(view, "renew", %{"id" => to_string(row.id)})
    assert {:ok, again} = BotTokens.verify(token, realm())
    assert again.expires_at == row.expires_at
  end

  test "a wrong name is said" do
    {:ok, view, _} = open(person("Bot User"))

    assert render_hook(view, "issue", %{"token" => %{"name" => " "}}) =~
             "Give the program a name"
  end

  defp bot_of(owner) do
    {:ok, account} = Bots.create_account()
    letters = for _ <- 1..8, into: "", do: <<Enum.random(?a..?z)>>

    character =
      BezgelorDb.DataCase.create_character!(account.id, %{
        name: "Bot" <> letters,
        realm_id: realm()
      })

    {:ok, _} =
      Bots.create_profile(%{
        character_id: character.id,
        account_id: account.id,
        owner_account_id: owner.id,
        realm_id: realm()
      })

    character
  end

  defp happened(name, attrs, ago_s \\ 60) do
    at = System.os_time(:microsecond) - ago_s * 1_000_000
    :ok = Postgres.write_events([Event.to_row(Taxonomy.fetch(name), attrs, at)])
  end

  test "what one's bots did, in the time chosen, and nobody else's" do
    me = person("Bot User")
    [mine, theirs] = [bot_of(me), bot_of(person("Bot User"))]
    for _ <- 1..3, do: happened(:combat_kill, %{character_id: mine.id, creature_id: 77})
    happened(:combat_kill, %{character_id: mine.id, creature_id: 77}, 3 * 86_400)
    happened(:combat_death, %{character_id: mine.id})
    for _ <- 1..9, do: happened(:combat_kill, %{character_id: theirs.id, creature_id: 78})

    {:ok, view, html} = open(me)
    assert html =~ mine.name
    refute html =~ theirs.name

    assert view |> element("#highlights") |> render() =~
             "#{mine.name} leads the hunt with 3 kills."

    assert view |> element("#highlights") |> render() =~ "3.0 kills for each death."
    row = view |> element("#bot-#{mine.id}") |> render()
    assert row =~ mine.name
    assert row =~ "not in the world"
    assert view |> element("#deaths") |> render() =~ "peak 1"
    assert view |> element("#quests") |> render() =~ "peak 0"

    view |> form("#range", range: "week") |> render_change()
    assert view |> element("#highlights") |> render() =~ "leads the hunt with 4 kills."
  end

  test "somebody without bots sees no statistics" do
    {:ok, view, _} = open(person("Bot User"))
    refute has_element?(view, "#totals")
  end

  test "the menu names the page only to those who may run bots, where bots run" do
    link = ~s(href="/settings/bots")

    layout =
      &render_component(fn a -> BezgelorPortalWeb.Layouts.app(a) end,
        current_account: &1,
        inner_content: ""
      )

    [may, may_not] = [person("Bot User"), person(nil)]
    refute layout.(may) =~ link

    for child <- BezgelorBots.Application.core(), do: start_supervised!(child)
    assert layout.(may) =~ link
    refute layout.(may_not) =~ link
  end

  test "signed out, it is not there" do
    assert {:error, {:redirect, %{to: "/login" <> _}}} = live(build_conn(), ~p"/settings/bots")
  end
end
