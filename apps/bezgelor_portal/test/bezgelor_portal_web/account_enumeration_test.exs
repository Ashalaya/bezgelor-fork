defmodule BezgelorPortalWeb.AccountEnumerationTest do
  @moduledoc """
  The website does not tell which email addresses have accounts. Sign-up answers the same for a
  registered address as for a new one, and mails the address's owner instead; the settings page's
  change of address counts its rate limit before it looks the new address up.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.Account
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  @password "hunter22hunter"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Mailbox.delete_all()
    :ok
  end

  defp email(prefix), do: "#{prefix}#{System.unique_integer([:positive])}@example.invalid"

  defp visitor do
    n = System.unique_integer([:positive])
    ip = "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"

    build_conn()
    |> Map.put(:remote_ip, {127, 0, 0, 1})
    |> Plug.Conn.put_req_header("x-forwarded-for", ip)
  end

  defp register(address) do
    {:ok, view, _html} = live(visitor(), ~p"/register")

    render_submit(view, "register", %{
      "registration" => %{
        "email" => address,
        "password" => @password,
        "password_confirmation" => @password,
        "terms_accepted" => "true"
      }
    })

    view
  end

  defp mails_to(address), do: Enum.filter(Mailbox.all(), &(&1.to == [{"", address}]))

  defp count_accounts(address),
    do: Repo.aggregate(from(a in Account, where: a.email == ^address), :count)

  describe "sign-up" do
    test "a registered address gets the same answer as a new one" do
      {:ok, existing} = Accounts.create_account(email("taken"), @password)

      new_view = register(email("new"))
      {"/login", new_flash} = assert_redirect(new_view)

      taken_view = register(existing.email)
      {"/login", taken_flash} = assert_redirect(taken_view)

      assert taken_flash == new_flash
      assert count_accounts(existing.email) == 1
    end

    test "the address's owner is told by mail, and nothing is sent to set up a second account" do
      {:ok, existing} = Accounts.create_account(email("taken"), @password)
      register(existing.email)

      assert [mail] = mails_to(existing.email)
      assert mail.subject =~ "already"
      refute mail.text_body =~ "/verify/"
    end

    test "letter case does not tell either" do
      {:ok, existing} = Accounts.create_account(email("taken"), @password)
      view = register(String.upcase(existing.email))
      assert {"/login", _flash} = assert_redirect(view)
    end

    test "an owner who has not verified the address yet gets the verification mail again" do
      {:ok, existing} = Accounts.register_account(email("unverified"), @password)
      Mailbox.delete_all()
      register(existing.email)

      assert [mail] = mails_to(existing.email)
      assert mail.text_body =~ "/verify/"
    end
  end

  describe "change of address on the settings page" do
    defp with_session(account_id),
      do: Plug.Test.init_test_session(build_conn(), %{"current_account_id" => account_id})

    test "the rate limit is counted before the new address is looked up" do
      {:ok, me} = Accounts.create_account(email("me"), @password)
      {:ok, view, _html} = live(with_session(me.id), ~p"/settings")

      change = fn address ->
        render_submit(view, "change_email", %{"email_change" => %{"new_email" => address}})
      end

      for _ <- 1..3 do
        {:ok, other} = Accounts.create_account(email("other"), @password)
        change.(other.email)
      end

      {:ok, other} = Accounts.create_account(email("other"), @password)
      html = change.(other.email)
      assert html =~ "Too many requests"
      refute html =~ "already in use"
    end
  end
end
