defmodule BezgelorWorld.Mail.AccountTradeableEdgeTest do
  @moduledoc """
  Edge cases of mailing account tradeable items between the characters of one account:
  who the recipient is (self, a deleted or renamed alt, another account), mixed and
  stacked attachments, the bind-on-equip case, full inboxes, returns and expiry after an
  alt is deleted, duplicated requests, and a seeded simulation of random sends checked
  against the rule.

  Like `BezgelorWorld.Mail.AccountTradeableTest` it uses made-up items, so it needs no
  extracted client tables.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  import Ecto.Query, only: [from: 2]
  import BezgelorWorld.MailFixtures

  alias BezgelorDb.Characters
  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{InventoryItem, Mail, MailAttachment}
  alias BezgelorWorld.Mail, as: WorldMail
  alias BezgelorWorld.Mail.Expiry
  alias BezgelorProtocol.Packets.World.{ServerMailResult, ServerMailTakeAttachment}

  # Made-up items beyond any client id: {id, bind_flags, flags, max_stack_count}.
  # bind_flags 0x08 binds on pickup, 0x10 on equip; flags 0x40000 is account tradeable.
  @acct_bop 990_100_101
  @plain_bop 990_100_102
  @acct_boe 990_100_103
  @acct_free 990_100_104
  @plain 990_100_105
  @acct_stack 990_100_106
  @items [
    {@acct_bop, 0x08, 0x40000, 1},
    {@plain_bop, 0x08, 0, 1},
    {@acct_boe, 0x10, 0x40000, 1},
    {@acct_free, 0, 0x40000, 1},
    {@plain, 0, 0, 1},
    {@acct_stack, 0x08, 0x40000, 5}
  ]

  setup do
    for {id, bind, flags, stack} <- @items do
      :ets.insert(
        :bezgelor_data_items,
        {id, %{id: id, bind_flags: bind, flags: flags, max_stack_count: stack}}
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

    limit = Application.get_env(:bezgelor_world, :mail_send_limit)
    Application.put_env(:bezgelor_world, :mail_send_limit, {1_000_000, 60_000})

    on_exit(fn ->
      for {id, _, _, _} <- @items do
        :ets.delete(:bezgelor_data_items, id)
        :ets.delete(:bezgelor_data_item_vendor_prices, id)
      end

      restore(:mail_send_limit, limit)
    end)

    main = player("Main", credits: 10_000_000)

    {:ok,
     main: main,
     alt: alt(main, "Alt", credits: 10_000_000),
     alt2: alt(main, "Altb"),
     other: player("Other")}
  end

  defp restore(key, nil), do: Application.delete_env(:bezgelor_world, key)
  defp restore(key, value), do: Application.put_env(:bezgelor_world, key, value)

  defp req(name, guids, extra \\ %{}) do
    Map.merge(
      %{
        name: name,
        realm: "",
        subject: "Edge",
        message: "Case",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 99,
        item_guids: guids
      },
      extra
    )
  end

  defp send(from, to, items, extra \\ %{}) do
    name = if is_binary(to), do: to, else: to.character.name
    result(WorldMail.send_mail(ctx(from), req(name, Enum.map(items, & &1.id), extra)))
  end

  defp result(packets), do: List.last(packets).result

  # An item in the bags, its row bound (bound on pickup or by equipping) when `bound`.
  defp item(p, item_id, bound \\ false, quantity \\ 1) do
    stack = Enum.find_value(@items, fn {id, _, _, s} -> if id == item_id, do: s end)
    row = give(p, item_id, quantity, stack)
    if bound, do: row |> Ecto.Changeset.change(bound: true) |> Repo.update!(), else: row
  end

  defp mail_count, do: Repo.aggregate(Mail, :count)
  defp inbox(p), do: Db.list_inbox(p.character.id)
  defp bag_ids(p), do: p |> bag_items() |> Enum.map(& &1.item_id) |> Enum.sort()

  defp take(p, mail, index \\ 0),
    do: WorldMail.take_attachment(ctx(p), %{mail_id: mail.id, index: index, mailbox_unit_id: 99})

  describe "who the recipient is" do
    test "your own name is refused before the items are looked at", %{main: m} do
      i = item(m, @acct_bop, true)
      assert send(m, m, [i]) == :mail_cannot_mail_self
      assert bag_ids(m) == [@acct_bop]
      assert mail_count() == 0
    end

    test "a deleted alt can't be found, and the item stays", %{main: m, alt: a} do
      {:ok, _} = Characters.delete_character(m.account.id, a.character.id)
      i = item(m, @acct_bop, true)
      assert send(m, a, [i]) == :mail_cannot_find_player
      assert bag_ids(m) == [@acct_bop]
    end

    test "a renamed alt gets it under the new name, and the old name is unknown",
         %{main: m, alt: a} do
      new_name = "Renamed" <> String.slice(a.character.name, 3..-1//1)
      {:ok, renamed} = Characters.admin_rename(a.character, new_name)

      assert send(m, a.character.name, [item(m, @acct_bop, true)]) == :mail_cannot_find_player
      assert send(m, renamed.name, [hd(bag_items(m))]) == :ok
      assert [%{attachments: [%{item_id: @acct_bop}]}] = inbox(a)
    end

    test "the name is matched trimmed and in any case", %{main: m, alt: a} do
      name = "  " <> String.upcase(a.character.name) <> " "
      assert send(m, name, [item(m, @acct_bop, true)]) == :ok
      assert [_] = inbox(a)
    end

    test "an alt of the recipient's account is not yours", %{main: m, other: o} do
      o_alt = alt(o, "Oalt")
      assert send(m, o_alt, [item(m, @acct_bop, true)]) == :mail_cannot_transfer_item
      assert send(o, o_alt, [item(o, @acct_bop, true)]) == :ok
    end
  end

  describe "what is attached" do
    test "one plain soulbound item stops the whole mail, nothing moves", %{main: m, alt: a} do
      items = [item(m, @acct_bop, true), item(m, @plain_bop), item(m, @plain)]
      credits = credits(m)

      assert send(m, a, items) == :mail_cannot_transfer_item
      assert bag_ids(m) == Enum.sort([@acct_bop, @plain_bop, @plain])
      assert credits(m) == credits
      assert mail_count() == 0
    end

    test "account items and ordinary ones go together to an alt, stacks whole",
         %{main: m, alt: a} do
      items = [item(m, @acct_bop, true), item(m, @plain), item(m, @acct_stack, false, 3)]
      assert send(m, a, items) == :ok
      assert bag_items(m) == []

      [mail] = inbox(a)

      assert Enum.map(mail.attachments, &{&1.item_id, &1.quantity, &1.bound}) == [
               {@acct_bop, 1, true},
               {@plain, 1, false},
               {@acct_stack, 3, false}
             ]
    end

    test "the same mix to another account is refused", %{main: m, other: o} do
      items = [item(m, @plain), item(m, @acct_stack, false, 3)]
      assert send(m, o, items) == :mail_cannot_transfer_item
      assert bag_ids(m) == Enum.sort([@acct_stack, @plain])
    end

    test "ten account items go, eleven don't", %{main: m, alt: a} do
      items = for _ <- 1..11, do: item(m, @acct_bop, true)
      assert send(m, a, items) == :mail_cannot_send_attachments
      assert send(m, a, Enum.take(items, 10)) == :ok
      assert [%{attachments: attachments}] = inbox(a)
      assert length(attachments) == 10
    end

    test "bind on equip with the bit: anyone until equipped, then only your alts",
         %{main: m, alt: a, other: o} do
      assert send(m, o, [item(m, @acct_boe)]) == :ok
      assert send(m, o, [item(m, @acct_boe, true)]) == :mail_cannot_transfer_item
      assert send(m, a, [hd(bag_items(m))]) == :ok
    end

    test "account tradeable without any binding goes to anyone", %{main: m, other: o} do
      assert send(m, o, [item(m, @acct_free)]) == :ok
    end

    test "a plain item whose row is bound stays refused, even to an alt", %{main: m, alt: a} do
      assert send(m, a, [item(m, @plain, true)]) == :mail_cannot_transfer_item
    end
  end

  describe "after it arrives" do
    test "it can go on to a second alt, but not out of the account",
         %{main: m, alt: a, alt2: b, other: o} do
      assert send(m, a, [item(m, @acct_bop, true)]) == :ok
      [mail] = inbox(a)
      take(a, mail)
      [row] = bag_items(a)
      assert row.bound

      assert send(a, o, [row]) == :mail_cannot_transfer_item
      assert send(a, b, [row]) == :ok
      assert [%{attachments: [%{item_id: @acct_bop, bound: true}]}] = inbox(b)
    end

    test "taking it twice gives one item", %{main: m, alt: a} do
      assert send(m, a, [item(m, @acct_bop, true)]) == :ok
      [mail] = inbox(a)
      assert %ServerMailTakeAttachment{result: :ok} = List.last(take(a, mail))
      assert %ServerMailTakeAttachment{result: :mail_no_attachment} = List.last(take(a, mail))
      assert bag_ids(a) == [@acct_bop]
    end

    test "take all collects every account item", %{main: m, alt: a} do
      items = [item(m, @acct_bop, true), item(m, @acct_stack, false, 2)]
      assert send(m, a, items) == :ok
      [mail] = inbox(a)
      WorldMail.take_all(ctx(a), %{mail_ids: [mail.id], mailbox_unit_id: 99})
      assert bag_ids(a) == [@acct_bop, @acct_stack]
    end

    test "a full alt inbox refuses it and it stays", %{main: m, alt: a} do
      inbox = Application.get_env(:bezgelor_world, :mail_max_inbox)
      Application.put_env(:bezgelor_world, :mail_max_inbox, 1)
      on_exit(fn -> restore(:mail_max_inbox, inbox) end)

      assert send(m, a, [], %{credits: 1}) == :ok
      assert send(m, a, [item(m, @acct_bop, true)]) == :mail_failed_to_create
      assert bag_ids(m) == [@acct_bop]
    end

    test "returned by the alt it comes back to the sender", %{main: m, alt: a} do
      assert send(m, a, [item(m, @acct_bop, true)]) == :ok
      [mail] = inbox(a)

      assert %ServerMailResult{result: :ok} =
               List.last(WorldMail.return_mail(ctx(a), %{mail_id: mail.id}))

      assert [%{attachments: [%{item_id: @acct_bop, bound: true}]}] = inbox(m)
    end

    test "if the alt it went to is deleted, expiry sends it back", %{main: m, alt: a} do
      assert send(m, a, [item(m, @acct_bop, true)]) == :ok
      [mail] = inbox(a)
      {:ok, _} = Characters.delete_character(m.account.id, a.character.id)

      Repo.update_all(from(x in Mail, where: x.id == ^mail.id),
        set: [expires_at: DateTime.add(DateTime.utc_now(), -5, :second)]
      )

      Expiry.sweep()
      assert [%{attachments: [%{item_id: @acct_bop, bound: true}]}] = inbox(m)
    end

    test "if the alt that sent it is deleted, it can't be returned but can still be taken",
         %{main: m, alt: a} do
      assert send(a, m, [item(a, @acct_bop, true)]) == :ok
      [mail] = inbox(m)
      {:ok, _} = Characters.delete_character(m.account.id, a.character.id)

      assert %ServerMailResult{result: :mail_cannot_return} =
               List.last(WorldMail.return_mail(ctx(m), %{mail_id: mail.id}))

      assert %ServerMailTakeAttachment{result: :ok} = List.last(take(m, mail))
      assert bag_ids(m) == [@acct_bop]
    end

    test "untaken mail from a deleted alt is deleted when it expires, like any mail",
         %{main: m, alt: a} do
      assert send(a, m, [item(a, @acct_bop, true)]) == :ok
      [mail] = inbox(m)
      {:ok, _} = Characters.delete_character(m.account.id, a.character.id)

      Repo.update_all(from(x in Mail, where: x.id == ^mail.id),
        set: [expires_at: DateTime.add(DateTime.utc_now(), -5, :second)]
      )

      Expiry.sweep()
      assert inbox(m) == []
      assert mail_count() == 0
    end

    test "a COD to an alt is paid and settled like any other", %{main: m, alt: a} do
      assert send(m, a, [item(m, @acct_bop, true)], %{cash_on_delivery: 500}) == :ok
      [mail] = inbox(a)
      before = credits(m)

      assert %ServerMailTakeAttachment{result: :mail_insufficient_funds} =
               List.last(take(a, mail))

      assert %ServerMailResult{result: :ok} =
               List.last(WorldMail.pay_cod(ctx(a), %{mail_id: mail.id, mailbox_unit_id: 99}))

      assert %ServerMailTakeAttachment{result: :ok} = List.last(take(a, mail))
      assert bag_ids(a) == [@acct_bop]
      # The COD comes back to the sender as a mail of credits.
      assert credits(m) == before
      assert Enum.any?(inbox(m), &(&1.currency_amount == 500))
    end
  end

  describe "duplicated requests" do
    test "the same item sent twice at once leaves in one mail only",
         %{main: m, alt: a, alt2: b} do
      i = item(m, @acct_bop, true)
      before = credits(m)

      results =
        [a, b]
        |> Enum.map(fn to -> Task.async(fn -> send(m, to, [i]) end) end)
        |> Enum.map(&Task.await(&1, 15_000))

      assert Enum.count(results, &(&1 == :ok)) == 1
      assert mail_count() == 1
      assert Repo.aggregate(MailAttachment, :count) == 1
      assert bag_items(m) == []
      # Postage was taken once: the same send again, on its own, costs the same.
      [mail] = Repo.all(Mail)
      assert mail.recipient_id in [a.character.id, b.character.id]
      one = before - credits(m)
      assert one > 0
      assert send(m, a, [item(m, @acct_bop, true)]) == :ok
      assert before - credits(m) == 2 * one
    end

    test "sending the same item again after it left is refused", %{main: m, alt: a} do
      i = item(m, @acct_bop, true)
      assert send(m, a, [i]) == :ok
      assert send(m, a, [i]) == :mail_invalid_inventory_slot
      assert mail_count() == 1
    end

    test "the same guid twice in one mail is refused", %{main: m, alt: a} do
      i = item(m, @acct_bop, true)
      assert send(m, a, [i, i]) == :mail_invalid_inventory_slot
    end
  end

  describe "simulation" do
    # Item kinds: {item id, row bound?}.
    @kinds [
      {@plain, false},
      {@plain, true},
      {@plain_bop, false},
      {@acct_bop, false},
      {@acct_bop, true},
      {@acct_boe, false},
      {@acct_boe, true},
      {@acct_free, false}
    ]
    @rounds 300

    test "random sends do what the rule says, and items are never lost or doubled",
         %{main: m, alt: a, alt2: b, other: o} do
      gone = alt(m, "Gone")
      {:ok, _} = Characters.delete_character(m.account.id, gone.character.id)
      :rand.seed(:exsss, {7, 11, 13})

      recipients = [self: m, alt: a, alt2: b, other: o, deleted: gone, unknown: "Nobodyhere"]

      outcomes =
        for _ <- 1..@rounds, reduce: %{} do
          seen ->
            {who, to} = Enum.random(recipients)
            kinds = for _ <- 1..Enum.random(1..4), do: Enum.random(@kinds)
            rows = Enum.map(kinds, fn {id, bound} -> item(m, id, bound) end)
            mails = mail_count()

            expected = expect(who, kinds)
            got = send(m, to, rows)
            assert got == expected, "#{who} #{inspect(kinds)}: #{inspect(got)}"

            if got == :ok do
              assert bag_items(m) == []
              assert mail_count() == mails + 1

              mail =
                Repo.one(from(x in Mail, order_by: [desc: x.id], limit: 1))
                |> Repo.preload(:attachments)

              assert mail.recipient_id == to.character.id

              assert mail.attachments
                     |> Enum.sort_by(& &1.index)
                     |> Enum.map(&{&1.item_id, &1.bound}) ==
                       kinds
            else
              assert bag_items(m) |> Enum.map(&{&1.item_id, &1.bound}) |> Enum.sort() ==
                       Enum.sort(kinds)

              assert mail_count() == mails
              Repo.delete_all(from(i in InventoryItem, where: i.character_id == ^m.character.id))
            end

            Map.update(seen, got, 1, &(&1 + 1))
        end

      # Every outcome came up.
      all = [:ok, :mail_cannot_transfer_item, :mail_cannot_mail_self, :mail_cannot_find_player]

      for r <- all do
        assert Map.get(outcomes, r, 0) > 0, "#{r} never came up: #{inspect(outcomes)}"
      end
    end

    defp expect(:self, _), do: :mail_cannot_mail_self
    defp expect(who, _) when who in [:deleted, :unknown], do: :mail_cannot_find_player

    defp expect(who, kinds) do
      own? = who in [:alt, :alt2]

      if Enum.all?(kinds, &allowed?(&1, own?)), do: :ok, else: :mail_cannot_transfer_item
    end

    # Soulbound (bound row, or bind on pickup) needs account tradeable and your own character.
    defp allowed?({id, bound}, own?) do
      soulbound = bound or id in [@plain_bop, @acct_bop]
      account = id in [@acct_bop, @acct_boe, @acct_free]
      not soulbound or (account and own?)
    end
  end
end
