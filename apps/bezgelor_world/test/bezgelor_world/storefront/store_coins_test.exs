defmodule BezgelorWorld.Storefront.StoreCoinsTest do
  @moduledoc """
  The tester command `/c store coins` (`Storefront.Commands`): own account, capped, testers only,
  never on production (`Storefront.TestingInstance`).
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.{Accounts, Authorization}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Storefront.{Commands, Mode, TestingInstance}

  @protobucks 11

  setup do
    saved = for key <- [:instance, :gm_commands_for_all], do: {key, Application.fetch_env(:bezgelor_world, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end

      Mode.put(:paid)
    end)

    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)
    Application.delete_env(:bezgelor_world, :instance)
    Mode.put(:paid)

    {account, character} = account_with_character()
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    {:ok, account: account, character: character, ctx: ctx}
  end

  defp production,
    do: Application.put_env(:bezgelor_world, :instance, name: "production", default_roles: "")

  test "production is refused, a testing or development node is allowed" do
    refute TestingInstance.allowed_instance?(:prod, "production")
    refute TestingInstance.allowed_instance?(:dev, "production")
    refute TestingInstance.allowed_instance?(:prod, nil)
    assert TestingInstance.allowed_instance?(:prod, "testing")
    assert TestingInstance.allowed_instance?(:dev, nil)
  end

  describe "/c store coins" do
    test "adds Protobucks to the caller's own account, capped per call", %{ctx: ctx} do
      assert {text, [%World.ServerAccountCurrencyGrant{type: @protobucks, new_amount: 500}], []} =
               Commands.run("store", ["coins", "500"], ctx)

      assert text =~ "500"

      assert {capped, [%World.ServerAccountCurrencyGrant{new_amount: 10_000_500}], []} =
               Commands.run("store", ["coins", "50000000"], ctx)

      assert capped =~ "at most 10000000"

      # left out: the cap
      assert {_, [%World.ServerAccountCurrencyGrant{new_amount: 20_000_500}], []} =
               Commands.run("store", ["coins"], ctx)

      assert {"Usage:" <> _, [], []} = Commands.run("store", ["coins", "0"], ctx)
      assert {"Usage:" <> _, [], []} = Commands.run("store", ["coins", "lots"], ctx)
      assert {"Usage:" <> _, [], []} = Commands.run("store", ["coins", "-5"], ctx)
      assert Currencies.balances(ctx.account_id)[@protobucks] == 20_000_500
    end

    test "is refused on a production label", %{ctx: ctx} do
      production()

      assert {"/c store coins is only for the testing server.", [], []} =
               Commands.run("store", ["coins", "500"], ctx)

      assert Currencies.balances(ctx.account_id) == %{}
    end

    test "needs tester.tools: refused for a player, run for a tester, both audited" do
      ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)

      [player, tester] =
        for role <- ["Player", "Tester"] do
          {:ok, account} =
            Accounts.create_account(
              "coins#{System.unique_integer([:positive])}@test.local",
              "password"
            )

          if role == "Tester",
            do:
              {:ok, _} =
                Authorization.assign_role(account, Authorization.get_role_by_name("Tester"))

          character = create_character!(account.id)

          %{
            account: account,
            state: %{
              session_data: %{
                account_id: account.id,
                character_id: character.id,
                character_name: character.name
              }
            }
          }
        end

      assert {:denied, "economy.grant_currency"} =
               ClientChatHandler.access(~w(store coins 100), player.state)

      ClientChatHandler.command("store coins 100", player.state)
      assert Currencies.balances(player.account.id) == %{}

      assert [%{details: %{"outcome" => "denied"}}] =
               Authorization.list_audit_log(admin_id: player.account.id)

      assert {:granted, "tester.tools"} =
               ClientChatHandler.access(~w(store coins 100), tester.state)

      ClientChatHandler.command("store coins 100", tester.state)
      assert Currencies.balances(tester.account.id)[@protobucks] == 100

      assert [
               %{
                 details: %{
                   "outcome" => "ran",
                   "permission" => "tester.tools",
                   "command" => "store coins 100"
                 }
               }
             ] =
               Authorization.list_audit_log(admin_id: tester.account.id)

      # the coins never go to another account: there is no target argument
      assert {"Usage:" <> _, [], []} =
               Commands.run("store", ["coins", "100", "Someone"], %{
                 account_id: tester.account.id,
                 character_id: nil
               })
    end
  end
end
