defmodule BezgelorWorld.MarketplacePropertiesTest do
  @moduledoc """
  Conservation: whatever random sequence of orders, matches, partial fills,
  cancels, listings, bids, buyouts, expiries and interrupted sweeps happens,
  credits and items are never created or lost. Every credit is in a purse, in
  an open row of the marketplace, in an uncollected mail, or was destroyed by a
  fee the events account for; every item is in an open row or a mail.

  A sweep that dies in the middle (a crash after some orders ended, or a failure
  inside one order's transaction) must leave the books balanced too, and the
  next sweep must finish the job.
  """
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database
  use ExUnitProperties

  alias BezgelorDb.{MarketLedger, Marketplace}
  alias BezgelorDb.Marketplace.Settings

  @moduletag :database
  @moduletag timeout: 600_000

  @commodity 800_001
  @weapons [800_101, 800_102]
  @players 4
  @gold 5_000_000
  # The real date: marketplace mail lasts 30 days, and the mail service's expiry sweep, which runs
  # on the real clock, would delete the mail of an older start with the credits and items in it.
  @t0 DateTime.utc_now()

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    {:ok, players: for(_ <- 1..@players, do: MarketLedger.player(@gold))}
  end

  # -- operations -------------------------------------------------------------------------

  defp op_gen do
    player = integer(0..(@players - 1))
    qty = integer(1..40)
    price = integer(1..60)

    one_of([
      tuple({constant(:sell), player, qty, price}),
      tuple({constant(:buy), player, qty, price}),
      tuple({constant(:sell_now), player, qty, price}),
      tuple({constant(:buy_now), player, qty, price}),
      tuple({constant(:cancel_order), player, integer(0..9)}),
      tuple({constant(:list), player, integer(1..500), one_of([constant(0), integer(500..2_000)]), integer(0..1)}),
      tuple({constant(:bid), player, integer(0..9), integer(0..2_000)}),
      tuple({constant(:buyout), player, integer(0..9)}),
      tuple({constant(:cancel_auction), player, integer(0..9)}),
      tuple({constant(:advance), integer(1..60)}),
      tuple({constant(:sweep_interrupted), integer(0..3)})
    ])
  end

  # The state a run threads through: the clock, what was escrowed, the fee events.
  defp new_state, do: %{now: @t0, items: 0, fees: 0, auction_items: %{}}

  defp settings(extra \\ []) do
    struct(%Settings{max_stack: fn _ -> 20 end, item_name: fn _ -> "Thing" end}, extra)
  end

  defp account(state, results) do
    results
    |> List.wrap()
    |> Enum.flat_map(&Map.get(&1, :events, []))
    |> Enum.reduce(state, fn
      {:market_fee, %{amount: amount}}, st -> %{st | fees: st.fees + amount}
      _, st -> st
    end)
  end

  defp pick(list, index), do: if(list == [], do: nil, else: Enum.at(list, rem(index, length(list))))

  defp run(op, players, state) do
    opts = [settings: settings(), now: state.now]
    p = fn i -> Enum.at(players, i) end

    case op do
      {side, i, qty, price} when side in [:sell, :buy, :sell_now, :buy_now] ->
        kind = if side in [:sell, :sell_now], do: :sell, else: :buy
        params = %{character_id: p.(i).id, item_id: @commodity, side: kind, quantity: qty, unit_price: price, immediate?: side in [:sell_now, :buy_now]}

        case Marketplace.place_order(params, opts ++ [escrow: fn -> :ok end]) do
          {:ok, r} -> account(%{state | items: state.items + if(kind == :sell, do: qty, else: 0)}, r)
          {:error, _} -> state
        end

      {:cancel_order, i, n} ->
        case pick(Marketplace.owned_orders(p.(i).id, state.now), n) do
          nil -> state
          order -> account(state, ok(Marketplace.cancel_order(order.id, p.(i).id, opts)))
        end

      {:list, i, min, buyout, w} ->
        item = %{item_id: Enum.at(@weapons, w), quantity: 1, max_stack: 1, family: 1, category: 1, type: 1, quality: 3, level: 5}

        case Marketplace.post_auction(%{seller_id: p.(i).id, item: item, min_bid: min, buyout: buyout, fee: 30}, opts ++ [escrow: fn -> :ok end]) do
          {:ok, r} -> account(%{state | items: state.items + 1}, r)
          {:error, _} -> state
        end

      {:bid, i, n, amount} ->
        case pick(Marketplace.list_auctions(), n) do
          nil -> state
          a -> account(state, ok(Marketplace.bid(a.id, p.(i).id, amount, opts)))
        end

      {:buyout, i, n} ->
        case pick(Marketplace.list_auctions(), n) do
          nil -> state
          a -> account(state, ok(Marketplace.bid(a.id, p.(i).id, max(a.buyout, 1), opts)))
        end

      {:cancel_auction, i, n} ->
        case pick(Marketplace.list_auctions(), n) do
          nil -> state
          a -> account(state, ok(Marketplace.cancel_auction(a.id, p.(i).id, opts)))
        end

      {:advance, hours} ->
        state = %{state | now: DateTime.add(state.now, hours * 3_600, :second)}
        account(state, sweep(settings(), state.now, []))

      {:sweep_interrupted, k} ->
        # A sweep that dies after `k` ends, then a sweep that finds the rest.
        counter = :counters.new(1, [])

        try do
          sweep(settings(), state.now, after_each: fn _id -> if :counters.get(counter, 1) >= k, do: throw(:crash), else: :counters.add(counter, 1, 1) end)
        catch
          :throw, :crash -> :ok
        end

        # books balance in the middle of the job
        assert_balanced(players, state)
        account(state, sweep(settings(), state.now, []))
    end
  end

  # What a sweep ended; its results carry the fee events (the crashed one is lost with its
  # exception, so the fees of its ends are found by the books instead: the checks below use
  # the fee events of every trade and listing recorded in the database).
  defp sweep(settings, now, extra) do
    orders = Marketplace.expire_orders([settings: settings, now: now] ++ extra)
    auctions = Marketplace.expire_auctions([settings: settings, now: now] ++ extra)
    orders ++ auctions
  end

  defp ok({:ok, r}), do: r
  defp ok({:error, _}), do: %{}

  # -- the books -------------------------------------------------------------------------

  # Credits: purses + open rows + uncollected mail + fees = what we started with.
  # The fees are those of the results we saw; a sweep cut short by a crash loses the events
  # of the ends it completed, so the destroyed total is also derived from the database
  # (trade fees, taxes and listing fees are rows; auction cuts are sold auctions).
  defp assert_balanced(players, state) do
    expected = @players * @gold
    destroyed = destroyed_total()
    actual = MarketLedger.credits() + destroyed

    assert actual == expected,
           "credits: books #{actual} (purses+rows+mail #{MarketLedger.credits()}, destroyed #{destroyed}), expected #{expected}"

    assert MarketLedger.items(@commodity) + Enum.sum(for w <- @weapons, do: MarketLedger.items(w)) == Process.get(:items_base, 0) + state.items,
           "items: books #{MarketLedger.items(@commodity) + Enum.sum(for w <- @weapons, do: MarketLedger.items(w))}, escrowed #{Process.get(:items_base, 0) + state.items}"

    holdings = Marketplace.holdings()

    for p <- players do
      assert MarketLedger.gold(p.id) >= 0
    end

    assert holdings.credits >= 0
  end

  import Ecto.Query, only: [from: 2]
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{MarketAuction, MarketOrder, MarketTrade}

  # trade cuts + the buy tax of every order + the listing fee and cut of every auction
  defp destroyed_total do
    cuts = Repo.one(from(t in MarketTrade, select: coalesce(sum(t.fee), 0))) |> int()
    taxes = Repo.one(from(o in MarketOrder, select: coalesce(sum(o.tax_paid), 0))) |> int()
    listing = Repo.one(from(a in MarketAuction, select: coalesce(sum(a.fee_paid), 0))) |> int()

    sold =
      Repo.all(from(a in MarketAuction, where: a.status == :sold, select: a.current_bid))
      |> Enum.map(&div(&1 * 12, 100))
      |> Enum.sum()

    cuts + taxes + listing + sold
  end

  defp int(nil), do: 0
  defp int(%Decimal{} = d), do: Decimal.to_integer(d)
  defp int(n), do: n

  # -- properties ----------------------------------------------------------------------------

  property "credits and items are conserved across any sequence", %{players: players} do
    check all(ops <- list_of(op_gen(), min_length: 5, max_length: 40), max_runs: 40) do
      state = Enum.reduce(ops, new_state(), fn op, state ->
        state = run(op, players, state)
        assert_balanced(players, state)
        state
      end)

      # Let everything run out: nothing is left in the marketplace, everything is in purses and mail.
      far = DateTime.add(state.now, 30 * 86_400, :second)
      sweep(settings(), far, [])
      assert_balanced(players, state)
      assert Marketplace.holdings().open_orders == 0
      assert Marketplace.holdings().open_auctions == 0
      assert Marketplace.holdings().credits == 0

      # The clock moves on for the next run so old rows stay old.
      Process.put(:items_base, Process.get(:items_base, 0) + state.items)
    end
  end

  property "a match never fills more than either side offered, at the resting price" do
    check all(
            sells <- list_of({integer(1..30), integer(1..60)}, max_length: 8),
            buy <- {integer(1..80), integer(1..60)},
            max_runs: 60
          ) do
      sellers = for _ <- sells, do: MarketLedger.player(0)
      buyer = MarketLedger.player(5_000_000)

      resting =
        for {{qty, price}, seller} <- Enum.zip(sells, sellers) do
          params = %{character_id: seller.id, item_id: @commodity, side: :sell, quantity: qty, unit_price: price}
          {:ok, r} = Marketplace.place_order(params, escrow: fn -> :ok end, settings: settings(), now: @t0)
          r.order
        end

      {buy_qty, buy_price} = buy
      params = %{character_id: buyer.id, item_id: @commodity, side: :buy, quantity: buy_qty, unit_price: buy_price}
      {:ok, r} = Marketplace.place_order(params, settings: settings(), now: @t0)

      offered = resting |> Enum.filter(&(&1.unit_price <= buy_price)) |> Enum.map(& &1.remaining) |> Enum.sum()
      assert r.filled == min(buy_qty, offered)
      assert Enum.all?(r.fills, &(&1.price <= buy_price))

      # price, then time
      priced = Enum.map(r.fills, &{&1.price, &1.maker_order_id})
      assert priced == Enum.sort(priced)

      # nothing negative, nothing over
      for order <- resting do
        now = Marketplace.get_order(order.id)
        assert now.remaining >= 0 and now.remaining <= now.quantity
      end

      # clean up for the next run
      Marketplace.expire_orders(settings: settings(), now: DateTime.add(@t0, 30 * 86_400, :second), limit: 1_000)
    end
  end

  # -- failures inside a transaction ----------------------------------------------------------

  test "a failure inside one order's transaction undoes it whole, and the next sweep finishes", %{players: [a, b | _]} do
    state = new_state()
    {:ok, _} = Marketplace.place_order(%{character_id: a.id, item_id: @commodity, side: :sell, quantity: 5, unit_price: 10}, settings: settings(), now: @t0, escrow: fn -> :ok end)
    {:ok, _} = Marketplace.place_order(%{character_id: b.id, item_id: @commodity, side: :buy, quantity: 5, unit_price: 3}, settings: settings(), now: DateTime.add(@t0, 1, :second))
    state = %{state | items: 5}
    far = DateTime.add(@t0, 8 * 86_400, :second)

    # the mailer splits items by the item's stack size: fail there, after the order is marked expired
    boom = settings(max_stack: fn _ -> raise "disk full" end)
    assert_raise RuntimeError, "disk full", fn -> Marketplace.expire_orders(settings: boom, now: far) end

    # nothing changed: both orders are still open, the books balance
    assert Marketplace.holdings().open_orders == 2
    assert_balanced([a, b], state)

    assert [_, _] = Marketplace.expire_orders(settings: settings(), now: far)
    assert Marketplace.holdings().open_orders == 0
    assert_balanced([a, b], state)
  end
end
