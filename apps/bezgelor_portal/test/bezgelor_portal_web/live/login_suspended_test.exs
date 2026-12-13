defmodule BezgelorPortalWeb.LoginSuspendedTest do
  @moduledoc """
  A banned or suspended account that signs in on the website with the right password is told so
  and given the support address, with a mailto link. Other refusals do not carry it.
  """

  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database

  import Phoenix.LiveViewTest

  alias BezgelorDb.Accounts

  @password "hunter22hunter"
  @help ~s(href="mailto:help@bezgelor.com")

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Hammer.delete_buckets("login:127.0.0.1")
    on_exit(fn -> Hammer.delete_buckets("login:127.0.0.1") end)
    :ok
  end

  defp account do
    {:ok, account} =
      Accounts.create_account(
        "susp#{System.unique_integer([:positive])}@example.invalid",
        @password
      )

    account
  end

  defp login(email, password) do
    {:ok, view, _html} = live(build_conn(), ~p"/login")
    render_submit(view, "login", %{"login" => %{"email" => email, "password" => password}})
  end

  test "a banned account is told so, with the support address" do
    a = account()
    {:ok, _} = Accounts.create_suspension(a, "test", nil)
    html = login(a.email, @password)
    assert html =~ "This account has been permanently banned."
    assert html =~ "Questions? Email"
    assert html =~ @help
    assert html =~ "help@bezgelor.com</a>"
  end

  test "a suspended account is told the time left, with the support address" do
    a = account()
    {:ok, _} = Accounts.create_suspension(a, "test", 7)
    html = login(a.email, @password)
    assert html =~ "This account is suspended. Time remaining:"
    assert html =~ "Questions? Email"
    assert html =~ @help
  end

  test "a wrong password gets neither the message nor the address" do
    a = account()
    {:ok, _} = Accounts.create_suspension(a, "test", nil)
    html = login(a.email, "wrong-password-1")
    assert html =~ "Invalid email or password."
    refute html =~ "banned"
    refute html =~ "help@bezgelor.com"
  end

  test "a closed account does not carry the address" do
    a = account()
    {:ok, _} = Accounts.soft_delete_account(a)
    html = login(a.email, @password)
    assert html =~ "This account is closed."
    refute html =~ "Questions? Email"
  end

  test "the address is gone when the next attempt is refused for another reason" do
    a = account()
    {:ok, _} = Accounts.create_suspension(a, "test", nil)
    {:ok, view, _} = live(build_conn(), ~p"/login")

    html =
      render_submit(view, "login", %{"login" => %{"email" => a.email, "password" => @password}})

    assert html =~ "help@bezgelor.com"

    html =
      render_submit(view, "login", %{
        "login" => %{"email" => a.email, "password" => "wrong-password-1"}
      })

    assert html =~ "Invalid email or password."
    refute html =~ "help@bezgelor.com"
  end
end
