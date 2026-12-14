defmodule BezgelorWorld.Storefront.Featured do
  @moduledoc """
  The offers of the store's **Featured Items** page: the category the client's home page lists
  (`Catalog.featured_category_id/0`, 76; 77 on a PTR client).

  The client's `Storefront:SetupFeatured` asks `StorefrontLib.GetOfferGroupsForCategory(76, {}, 0)`
  and shows the groups it returns, in that order. The client attaches a group to a category only
  when the category is in the categories message (`0x14044b750`, binary search by id), so the
  featured category is sent with the catalog and the groups named for it carry it in their
  `categories` list, next to their own category.

  ## Selection (designed)

    * one offer per kind in `@kinds`: the **cheapest active** offer of that kind (the lowest
      premium price, then the lowest id). That is affordable by construction, deterministic for
      the same catalog and prices, and spans the kinds a player buys first (a mount, a pet, a dye
      bag, a costume kit, a toy, a title, ...);

  At most `@kinds` offers (ten); the page order is the selection order (the client may
  re-sort it by the player's own filter).
  """

  @kinds [
    :mount,
    :pet,
    :dye_bag,
    :costume_kit,
    :toy,
    :title,
    :mount_flair,
    :boost,
    :costume_piece,
    :dye
  ]

  @doc "The kinds the page takes one offer of, in page order."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc """
  The featured offers, in page order, from the active offers (`Storefront.catalog/0` shape, with
  `:kind`, `:premium_price` and `:id`).
  """
  @spec select([map()]) :: [map()]
  def select(active_offers) do
    by_kind = Enum.group_by(active_offers, & &1.kind)

    Enum.flat_map(@kinds, fn kind ->
      case Map.get(by_kind, kind, []) do
        [] -> []
        list -> [Enum.min_by(list, &{&1.premium_price, &1.id})]
      end
    end)
  end
end
