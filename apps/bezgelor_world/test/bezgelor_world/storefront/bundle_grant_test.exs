defmodule BezgelorWorld.Storefront.BundleGrantTest do
  @moduledoc """
  What a purchase of a bundle offer puts in the account: the offer's service-token pack grants the
  tokens the client's AccountItem row names, and an offer that lists an AccountItem with a count
  (a three-pack of flasks) adds that many rows.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.AccountItems, as: DbItems
  alias BezgelorWorld.Account.{Currencies, Items}
  alias BezgelorWorld.Storefront, as: Shop
  alias BezgelorWorld.Storefront.{Catalog, Mode}

  @protobucks 11
  @service_token 9

  setup do
    {account, character} = account_with_character()
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    # The suite runs on the designed catalog; the live store sells retail's offers.
    Application.put_env(:bezgelor_world, :storefront_catalog, :retail)
    Catalog.reload()

    on_exit(fn ->
      Mode.put(:paid)
      Application.put_env(:bezgelor_world, :storefront_catalog, :designed)
      Catalog.reload()
    end)

    Mode.put(:paid)
    {:ok, _, _} = Currencies.grant(account.id, @protobucks, 10_000, "test")
    {:ok, account: account, ctx: ctx}
  end

  defp buy(ctx, offer_id) do
    offer = Shop.offer(offer_id)
    assert offer, "offer #{offer_id} is not in the catalog"

    request = %{
      offer_id: offer.id,
      currency_id: @protobucks,
      price: offer.premium_price / 1,
      category_id: offer.category_id,
      quantity: 1,
      character_id: 0,
      friend_id: 0,
      gift_name: ""
    }

    {packets, _} = Shop.purchase(ctx, request)

    assert Enum.any?(
             packets,
             &match?(
               %BezgelorProtocol.Packets.World.ServerStorePurchaseOfferResult{success: true},
               &1
             )
           )
  end

  defp take_all(ctx) do
    for row <- DbItems.list(ctx.account_id), do: Items.take(ctx, row.id)
  end

  for {offer_id, tokens} <- [{1748, 30}, {1749, 140}, {1750, 300}] do
    test "the service-token offer #{offer_id} grants #{tokens} tokens", %{
      ctx: ctx,
      account: account
    } do
      buy(ctx, unquote(offer_id))
      take_all(ctx)
      assert Currencies.balances(account.id)[@service_token] == unquote(tokens)
    end
  end

  test "a three-pack of flasks adds three account items", %{ctx: ctx, account: account} do
    buy(ctx, 2158)
    assert length(DbItems.list(account.id)) == 3
  end
end
