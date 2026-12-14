defmodule BezgelorWorld.Mail.AccountTradeableRulesTest do
  @moduledoc """
  Account tradeable items (Item2 `flags` 0x40000, the client's `Item:IsAccountTradeable()`)
  are soulbound, but may be mailed to another character on the sender's account.
  """
  # Not async: the made-up items are put in the shared item table.
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Mail.Rules
  alias BezgelorWorld.Trade.Rules, as: TradeRules

  # Made-up items beyond any client id: bind on pickup (bind_flags 0x08), one of them
  # account tradeable (flags 0x40000).
  @account_bop 990_100_001
  @plain_bop 990_100_002

  setup do
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)
    items = [{@account_bop, 0x40000}, {@plain_bop, 0}]

    for {id, flags} <- items do
      :ets.insert(
        :bezgelor_data_items,
        {id, %{id: id, bind_flags: 0x08, flags: flags, max_stack_count: 1}}
      )
    end

    on_exit(fn -> for {id, _} <- items, do: :ets.delete(:bezgelor_data_items, id) end)
    :ok
  end

  defp req,
    do: %{
      name: "Alt",
      realm: "",
      subject: "Hi",
      message: "Body",
      credits: 0,
      cash_on_delivery: 0,
      delivery_speed: 1,
      mailbox_unit_id: 9,
      item_guids: [1]
    }

  defp facts(item_id, bound, extra \\ %{}) do
    Map.merge(
      %{
        recipient: %{id: 2},
        sender_id: 1,
        at_mailbox?: true,
        items: [
          %{
            guid: 1,
            item: %{id: 1, item_id: item_id, location: 1, quantity: 1, stored: %{bound: bound}}
          }
        ],
        sell_credits: [0],
        credits: 100_000,
        recipient_mail_count: 0,
        blocked?: false
      },
      extra
    )
  end

  test "account_tradeable?/1 reads Item2 flags bit 0x40000" do
    assert TradeRules.account_tradeable?(@account_bop)
    refute TradeRules.account_tradeable?(@plain_bop)
    refute TradeRules.account_tradeable?(990_100_999)
    # Still soulbound for trade, the auction house and the guild bank.
    assert TradeRules.soulbound?(@account_bop)
  end

  test "an account tradeable item goes to a character on the same account, bound or not" do
    assert {:ok, _} = Rules.check_send(req(), facts(@account_bop, false, %{same_account?: true}))
    assert {:ok, _} = Rules.check_send(req(), facts(@account_bop, true, %{same_account?: true}))
  end

  test "an account tradeable item is refused to another account" do
    assert {:error, :mail_cannot_transfer_item} =
             Rules.check_send(req(), facts(@account_bop, false, %{same_account?: false}))

    # A caller that doesn't say counts as another account.
    assert {:error, :mail_cannot_transfer_item} =
             Rules.check_send(req(), facts(@account_bop, true))
  end

  test "other soulbound items stay refused on the same account" do
    assert {:error, :mail_cannot_transfer_item} =
             Rules.check_send(req(), facts(@plain_bop, false, %{same_account?: true}))

    # An item the tables don't know, bound by its row.
    assert {:error, :mail_cannot_transfer_item} =
             Rules.check_send(req(), facts(990_100_999, true, %{same_account?: true}))
  end
end

defmodule BezgelorWorld.Mail.AccountTradeableTest do
  @moduledoc """
  Mailing an account tradeable item between the characters of one account, against the
  database: the send, taking it out, returning it, and the refusals.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  import BezgelorWorld.MailFixtures

  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Mail
  alias BezgelorProtocol.Packets.World.{ServerMailResult, ServerMailTakeAttachment}

  # Made-up items beyond any client id, as in the rules test above, each with a sell price
  # of its own (ItemVendorPrice) so that postage needs no client table.
  @account_bop 990_100_011
  @plain_bop 990_100_012

  setup do
    items = [{@account_bop, 0x40000}, {@plain_bop, 0}]

    for {id, flags} <- items do
      :ets.insert(
        :bezgelor_data_items,
        {id, %{id: id, bind_flags: 0x08, flags: flags, max_stack_count: 1}}
      )

      :ets.insert(
        :bezgelor_data_item_vendor_prices,
        {id,
         %{
           currencyTypeId0SellToVendor: 1,
           currencyAmount0SellToVendor: 10,
           currencyTypeId1SellToVendor: 0,
           currencyAmount1SellToVendor: 0
         }}
      )
    end

    on_exit(fn ->
      for {id, _} <- items do
        :ets.delete(:bezgelor_data_items, id)
        :ets.delete(:bezgelor_data_item_vendor_prices, id)
      end
    end)

    main = player("Main")
    {:ok, main: main, alt: alt(main, "Alt"), other: player("Other")}
  end

  defp send_req(to, item, extra \\ %{}) do
    Map.merge(
      %{
        name: to.character.name,
        realm: "",
        subject: "For my alt",
        message: "Here you go",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 99,
        item_guids: [item.id]
      },
      extra
    )
  end

  # An item in the bags; `bound` as when it was equipped (bind on equip) or bound on pickup.
  defp give_bound(p, item_id) do
    item = give(p, item_id, 1)
    item |> Ecto.Changeset.change(bound: true) |> Repo.update!()
  end

  test "goes to another character on the same account and keeps its binding", %{main: m, alt: a} do
    item = give_bound(m, @account_bop)

    assert %ServerMailResult{result: :ok} = List.last(Mail.send_mail(ctx(m), send_req(a, item)))
    assert bag_items(m) == []

    [mail] = Db.list_inbox(a.character.id)
    assert [%{item_id: @account_bop, bound: true}] = mail.attachments

    assert %ServerMailTakeAttachment{result: :ok} =
             List.last(
               Mail.take_attachment(ctx(a), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})
             )

    assert [%InventoryItem{item_id: @account_bop, bound: true}] = bag_items(a)
  end

  test "can go back the other way, as a COD, and be returned", %{main: m, alt: a} do
    item = give_bound(m, @account_bop)
    assert %{result: :ok} = List.last(Mail.send_mail(ctx(m), send_req(a, item)))
    [mail] = Db.list_inbox(a.character.id)
    Mail.take_attachment(ctx(a), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

    [back] = bag_items(a)

    assert %{result: :ok} =
             List.last(Mail.send_mail(ctx(a), send_req(m, back, %{cash_on_delivery: 100})))

    [cod] = Db.list_inbox(m.character.id)
    assert cod.is_cash_on_delivery

    # Refusing the COD returns it to the alt, attachment and all.
    assert [_, %ServerMailResult{result: :ok}] = Mail.return_mail(ctx(m), %{mail_id: cod.id})
    assert [returned] = Db.list_inbox(a.character.id) |> Enum.filter(&(&1.id == cod.id))
    assert [%{item_id: @account_bop}] = returned.attachments
  end

  test "is refused to a character on another account and stays in the bags", %{main: m, other: o} do
    item = give_bound(m, @account_bop)

    assert [%ServerMailResult{result: :mail_cannot_transfer_item}] =
             Mail.send_mail(ctx(m), send_req(o, item))

    assert [%InventoryItem{item_id: @account_bop}] = bag_items(m)
    assert Db.list_inbox(o.character.id) == []
  end

  test "a soulbound item that is not account tradeable is refused on the same account too",
       %{main: m, alt: a} do
    item = give(m, @plain_bop, 1)

    assert [%ServerMailResult{result: :mail_cannot_transfer_item}] =
             Mail.send_mail(ctx(m), send_req(a, item))

    assert [%InventoryItem{item_id: @plain_bop}] = bag_items(m)
  end
end
