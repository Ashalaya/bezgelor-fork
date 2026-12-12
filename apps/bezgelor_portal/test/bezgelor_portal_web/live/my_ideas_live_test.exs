defmodule BezgelorPortalWeb.MyIdeasLiveTest do
  @moduledoc """
  The player's own suggestions on the website: the ten newest on the dashboard and all of them at
  `/dashboard/ideas`, 50 a page, the full text of each. An account sees only its own, whatever its
  role, and no status; a signed-out visitor is sent to sign in.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.{Accounts, PlayerIdeas}

  defp account do
    {:ok, a} =
      Accounts.create_account(
        "player#{System.unique_integer([:positive])}@test.local",
        "password"
      )

    a
  end

  defp signed_in(account),
    do: Phoenix.ConnTest.init_test_session(build_conn(), %{current_account_id: account.id})

  defp idea(account_id, text, minutes \\ 0) do
    {:ok, idea} =
      PlayerIdeas.create(%{
        account_id: account_id,
        character_name: "Dreamer",
        text: text,
        inserted_at: DateTime.add(~U[2026-12-08 12:00:00.000000Z], minutes, :minute)
      })

    idea
  end

  defp ideas(account_id, n), do: for(i <- 1..n, do: idea(account_id, "words #{i}", i))

  defp ids(html) do
    Regex.scan(~r/id="my-idea-(\d+)"/, html) |> Enum.map(fn [_, id] -> String.to_integer(id) end)
  end

  describe "the dashboard" do
    test "shows the ten newest, newest first, and links to all of them" do
      me = account()
      all = ideas(me.id, 12)

      {:ok, view, html} = live(signed_in(me), ~p"/dashboard")

      assert ids(html) == all |> Enum.map(& &1.id) |> Enum.reverse() |> Enum.take(10)
      assert has_element?(view, ~s(#my-ideas a[href="/dashboard/ideas"]), "See all 12 ideas")
      assert has_element?(view, "#my-ideas", "Dreamer")
      assert has_element?(view, "#my-ideas", "2026-12-08")
    end

    test "with none, says how to send one" do
      {:ok, view, html} = live(signed_in(account()), ~p"/dashboard")

      assert has_element?(view, "#my-ideas", "/c idea")
      assert ids(html) == []
      refute has_element?(view, ~s(a[href="/dashboard/ideas"]))
    end
  end

  describe "the whole list" do
    test "shows the full text, escaped, with the character and date and no status" do
      me = account()
      long = String.duplicate("more hats please ", 25) <> "<script>alert(1)</script> END"
      i = idea(me.id, long)
      {:ok, _} = PlayerIdeas.set_status(i, "declined")

      {:ok, view, html} = live(signed_in(me), ~p"/dashboard/ideas")

      assert has_element?(view, "#my-idea-#{i.id}", "END")
      assert has_element?(view, "#my-idea-#{i.id}", "Dreamer")
      assert has_element?(view, "#my-idea-#{i.id}", "2026-12-08")
      refute html =~ "<script>alert(1)</script>"
      assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
      refute has_element?(view, "#my-ideas", "declined")
    end

    test "is 50 a page, newest first" do
      me = account()
      all = ideas(me.id, 51)

      {:ok, view, first} = live(signed_in(me), ~p"/dashboard/ideas")
      assert ids(first) == all |> Enum.map(& &1.id) |> Enum.reverse() |> Enum.take(50)
      assert has_element?(view, "#my-ideas-total", "51")

      {:ok, _, second} = live(signed_in(me), ~p"/dashboard/ideas?#{%{page: 2}}")
      assert ids(second) == [hd(all).id]

      {:ok, _, junk} = live(signed_in(me), ~p"/dashboard/ideas?#{%{page: "x"}}")
      assert ids(junk) == ids(first)
    end
  end

  describe "only the account's own" do
    test "another account sees nothing of it, on either page, whatever the parameters" do
      mine = account()
      other = account()
      i = idea(mine.id, "SECRET-PLAN")
      theirs = idea(other.id, "their own words")

      for path <- [
            ~p"/dashboard",
            ~p"/dashboard/ideas",
            ~p"/dashboard/ideas?#{%{account_id: mine.id, id: i.id}}"
          ] do
        {:ok, _, html} = live(signed_in(other), path)
        refute html =~ "SECRET-PLAN"
        assert ids(html) == [theirs.id]
      end
    end

    @tag permissions: ["ideas.view", "ideas.review"]
    test "staff roles get nothing more here", %{conn: conn} do
      i = idea(account().id, "SECRET-PLAN")

      for path <- [~p"/dashboard", ~p"/dashboard/ideas"] do
        {:ok, _, html} = live(conn, path)
        refute html =~ "SECRET-PLAN"
        refute i.id in ids(html)
      end
    end

    test "a signed-out visitor is sent to sign in" do
      assert {:error, {:redirect, %{to: "/login" <> _}}} =
               live(build_conn(), ~p"/dashboard/ideas")
    end
  end
end
