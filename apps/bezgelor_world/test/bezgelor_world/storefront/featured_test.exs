defmodule BezgelorWorld.Storefront.FeaturedTest do
  @moduledoc """
  The Featured Items selection (`Storefront.Featured`): one cheapest offer per kind, bounded, stable,
  and independent of the order the offers come in. Built from plain maps, so it needs no client tables.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Storefront.Featured

  defp offer(id, kind, price),
    do: %{id: id, kind: kind, premium_price: price, name: "#{kind} #{id}"}

  test "takes the cheapest offer of each kind, ties by the lowest id, in page order" do
    offers = [
      offer(30, :mount, 18),
      offer(10, :mount, 9),
      offer(11, :mount, 9),
      offer(20, :pet, 8),
      offer(40, :dye, 2),
      offer(41, :dye_bag, 5),
      offer(42, :toy, 6),
      # a kind the page does not take
      offer(50, :decor, 1)
    ]

    # page order is Featured.kinds/0: mount, pet, dye bag, costume kit, toy, ..., dye
    assert Enum.map(Featured.select(offers), & &1.id) == [10, 20, 41, 42, 40]
  end

  test "the same offers in another order give the same page" do
    kinds = Featured.kinds()
    offers = for id <- 1..60, do: offer(id, Enum.at(kinds, rem(id, 10)), rem(id * 7, 50) + 1)

    assert Featured.select(offers) == Featured.select(Enum.reverse(offers))
    assert Featured.select(offers) == Featured.select(Enum.shuffle(offers))
  end

  test "bounded: one offer per kind" do
    kinds = Featured.kinds()
    real = for {kind, i} <- Enum.with_index(kinds), do: offer(100 + i, kind, 3)

    page = Featured.select(real ++ real)

    assert length(page) == length(kinds)
    assert page |> Enum.map(& &1.kind) |> Enum.uniq() |> length() == length(kinds)
    assert Featured.select([]) == []
  end
end
