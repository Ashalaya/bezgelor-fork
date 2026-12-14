defmodule BezgelorWorld.Storefront.Pricing do
  @moduledoc """
  The designed prices of the storefront. **The client has no prices**: no table or
  message in the client data lists them (the retail server sent them from its
  database), so every number here is a designed value, listed in
  `docs/design/designed-values.md` ("Storefront").

  A price is in premium currency (Protobucks; NCoin is offered at the same price) and
  in Omnibits. The premium price is a base per kind of item times a quality factor,
  rounded up; the Omnibit price is the premium price times `omnibits_per_premium/0`.
  Entitlements and currency bundles have their own prices (`entitlement/2`,
  `currency_bundle/2`).

  The scale is a guess at a plausible F2P store: a mount costs about 18 premium
  coins (retail players remember mounts in the low tens), a costume piece 3, a dye 2.
  Staff change any price per offer on the portal's store page (`store_offer_settings`).
  """

  # Base premium price per kind of item.
  @base %{
    mount: 18,
    mount_flair: 4,
    pet: 8,
    costume_piece: 3,
    costume_weapon: 4,
    costume_kit: 9,
    dye: 2,
    dye_bag: 5,
    title: 4,
    house: 30,
    remodel: 6,
    fabkit: 8,
    decor: 2,
    decor_bag: 6,
    disguise: 5,
    toy: 6,
    boost: 10,
    bag: 5,
    lockbox_key: 2,
    misc: 4
  }

  # Kinds whose price grows with the item's quality (Item2 quality 4 and up).
  @quality_scaled [:mount, :pet, :costume_piece, :costume_weapon, :costume_kit, :decor, :house, :dye, :title]

  # The entitlements sold in the store (the others in AccountItem.tbl are tester,
  # Cosmic Reward and internal entries) with their designed premium price per unit; the
  # price of an account item is the unit price times the entitlement count it grants
  # (Extra Decor Slots x500, Character Slot Unlock x1 or x10). Ids are Entitlement.tbl's.
  @entitlement_unit %{
    # Character Slot Unlock
    12 => 8.0,
    # Costume Slot Unlock
    3 => 6.0,
    # Auction House Slot Unlock, Commodities Slot Unlock
    23 => 0.1,
    25 => 0.1,
    # Extra Decor Slots
    26 => 0.02,
    # Extra Bank Slot
    27 => 3.0,
    # Costume Display Unlock
    36 => 0.05,
    # Chua Warrior, Aurin Engineer (race and class unlocks)
    61 => 15.0,
    62 => 15.0,
    # Extra Supply Satchel Slots
    71 => 0.02,
    # Shared Realm Bank Unlock, Shared Realm Bank Slots
    74 => 20.0,
    75 => 2.0
  }

  # Premium price of one unit of an account currency, for account items that grant it.
  @currency_unit %{
    # Realm Transfer, Character Rename Token
    2 => 12.0,
    3 => 6.0,
    # Fortune Coin, Mystic Shiny
    5 => 1.0,
    # Service Token: ten tokens for one premium coin
    9 => 0.1,
    # Character Boost Token
    13 => 25.0
  }

  # The Beginner Basics offers (AccountItem id => prices), sold for what the quests that send a new
  # player to the store say. Title: Smart Shopper (875): Learning to Shop (10510) has the player buy
  # it "with your OmniBit" from Beginner Basics, so 1 Omnibit (and 1 premium coin). Production
  # report 6 (bez-y95j): priced as any title it cost 800 Omnibits.
  @beginner_basics %{
    875 => %{premium: 1, omnibits: 1}
  }

  @omnibits_per_premium 100

  @doc "Omnibits one premium coin is worth in the store (designed)."
  def omnibits_per_premium, do: @omnibits_per_premium

  @doc """
  The Beginner Basics offers, `%{account_item_id => %{premium, omnibits}}`: priced for the quests
  that send a new player to the store, not by their kind (`Storefront.Catalog` puts them in the
  Beginner Basics category).
  """
  @spec beginner_basics() :: %{pos_integer() => %{premium: pos_integer(), omnibits: pos_integer()}}
  def beginner_basics, do: @beginner_basics

  @doc "Base premium price of a kind of item."
  @spec base(atom()) :: pos_integer()
  def base(kind), do: Map.get(@base, kind, @base.misc)

  @doc "Premium price of an item of `kind` and Item2 quality `quality`."
  @spec item(atom(), integer() | nil) :: pos_integer()
  def item(kind, quality) do
    factor = if kind in @quality_scaled, do: quality_factor(quality), else: 1.0
    max(ceil(base(kind) * factor), 1)
  end

  @doc "Entitlement ids the store sells."
  @spec sold_entitlements() :: [integer()]
  def sold_entitlements, do: Map.keys(@entitlement_unit)

  @doc "Premium price of an account item that grants `count` of an entitlement, or nil if not sold."
  @spec entitlement(integer(), integer()) :: pos_integer() | nil
  def entitlement(entitlement_id, count) do
    case Map.fetch(@entitlement_unit, entitlement_id) do
      {:ok, unit} -> max(ceil(unit * count), 1)
      :error -> nil
    end
  end

  @doc "Account currencies the store sells bundles of (the others are earned or granted, not sold)."
  @spec sold_currencies() :: [integer()]
  def sold_currencies, do: Map.keys(@currency_unit)

  @doc "Premium price of `amount` of account currency `currency_id`."
  @spec currency_bundle(integer(), integer()) :: pos_integer()
  def currency_bundle(currency_id, amount) do
    max(ceil(Map.get(@currency_unit, currency_id, 1.0) * amount), 1)
  end

  @doc "The Omnibit price for a premium price."
  @spec alternative(non_neg_integer()) :: non_neg_integer()
  def alternative(premium), do: premium * @omnibits_per_premium

  defp quality_factor(q) when q in [nil, 0, 1, 2, 3], do: 1.0
  defp quality_factor(4), do: 1.5
  defp quality_factor(5), do: 2.0
  defp quality_factor(6), do: 3.0
  defp quality_factor(_), do: 4.0
end
