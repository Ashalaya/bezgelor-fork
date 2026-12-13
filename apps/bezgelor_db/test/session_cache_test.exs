defmodule BezgelorDb.SessionCacheTest do
  @moduledoc """
  The session cache of `BezgelorDb.WriteBehind`: an online character's inventory
  is kept in memory from world entry to logout, `BezgelorDb.Inventory.load_items/1`
  serves it without a flush or a query, and every write to the character's items
  (whoever makes it) leaves the cache empty or equal to the database.

  Every `BezgelorDb` function that writes `inventory_items` has a test here;
  the writes made by the world (`BezgelorWorld.Inventory.commit/2`) are in
  `BezgelorWorld.WriteBehind.SessionCacheTest`.
  """
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.{Inventory, Repo, Trades, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.WriteBehind.Tables

  setup do
    {_, a} = account_with_character()
    {_, b} = account_with_character()
    {:ok, a: a, b: b}
  end

  # -- helpers ------------------------------------------------------------------------

  defp put_item(character, slot, item_id, attrs \\ %{}) do
    {:ok, item} =
      %InventoryItem{}
      |> InventoryItem.changeset(
        Map.merge(
          %{
            character_id: character.id,
            item_id: item_id,
            container_type: :bag,
            slot: slot,
            quantity: 1,
            max_stack: 1
          },
          attrs
        )
      )
      |> Repo.insert()

    item
  end

  defp rows(cid),
    do: Repo.all(from(i in InventoryItem, where: i.character_id == ^cid, order_by: i.id))

  # What a reader of the cache and a reader of the database must agree on.
  defp view(items) do
    items
    |> Enum.map(
      &{&1.id, &1.character_id, &1.item_id, &1.container_type, &1.slot, &1.quantity,
       &1.durability, &1.imbuement_progress}
    )
    |> Enum.sort()
  end

  # The session is open and the cache holds the character's items.
  defp seed(character) do
    items = Inventory.seed_session(character.id)
    assert {:hit, cached, _version} = Tables.session_read(character.id, :inventory)
    assert view(cached) == view(rows(character.id))
    items
  end

  # Whatever the cache serves is what the database has.
  defp assert_fresh(character) do
    case Tables.session_read(character.id, :inventory) do
      {:hit, cached, _} -> assert view(cached) == view(rows(character.id))
      {:miss, _} -> :ok
    end

    assert {:session, items, _} = Inventory.load_items(character.id)
    assert view(items) == view(rows(character.id))
  end

  # -- the session ------------------------------------------------------------------------

  describe "the session" do
    test "without one the cache is not used", %{a: a} do
      put_item(a, 0, 100)
      assert :closed = Tables.session_read(a.id, :inventory)
      assert :closed = Inventory.load_items(a.id)
      refute WriteBehind.session?(a.id)
    end

    test "opening it starts empty, and the first read fills it", %{a: a} do
      put_item(a, 0, 100)
      :ok = WriteBehind.open_session(a.id)
      assert WriteBehind.session?(a.id)
      assert {:miss, _} = Tables.session_read(a.id, :inventory)

      assert {:session, [%{item_id: 100}], _} = Inventory.load_items(a.id)
      assert {:hit, [%{item_id: 100}], _} = Tables.session_read(a.id, :inventory)
    end

    test "a hit makes no query and waits for no write", %{a: a} do
      put_item(a, 0, 100)
      seed(a)

      # A job is queued and not written yet: a flush would have to wait for it.
      writer = start_writer(a.id)
      :ok = :sys.suspend(writer)
      :ok = WriteBehind.enqueue(a.id, :inventory, fn -> :ok end, what: "pending")
      assert WriteBehind.pending(a.id) == 1

      test = self()
      id = "session-cache-no-query-#{System.unique_integer([:positive])}"

      :telemetry.attach_many(
        id,
        [[:bezgelor_db, :repo, :query], [:bezgelor_db, :write_behind, :flush]],
        fn event, _, _, _ -> if self() == test, do: send(test, {:telemetry, event}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)

      assert {:session, [%{item_id: 100}], _} = Inventory.load_items(a.id)
      refute_received {:telemetry, _}
      assert WriteBehind.pending(a.id) == 1

      :ok = :sys.resume(writer)
      :ok = WriteBehind.flush(a.id)
    end

    test "the statistics count the hits, the misses and the refused fills", %{a: a} do
      put_item(a, 0, 100)
      WriteBehind.Stats.reset()

      :ok = WriteBehind.open_session(a.id)
      {:session, _, _} = Inventory.load_items(a.id)
      {:session, _, _} = Inventory.load_items(a.id)
      {:session, _, _} = Inventory.load_items(a.id)
      :ok = WriteBehind.invalidate(a.id, :inventory)
      {:miss, version} = WriteBehind.session_read(a.id, :inventory)
      :stale = WriteBehind.session_fill(a.id, :inventory, version - 1, [])

      assert %{hits: 2, misses: 2, stale: 1} = WriteBehind.Stats.snapshot().session
    end

    test "closing it drops the cache", %{a: a} do
      put_item(a, 0, 100)
      seed(a)
      :ok = WriteBehind.close_session(a.id)
      assert :closed = Tables.session_read(a.id, :inventory)
      refute WriteBehind.session?(a.id)
    end

    test "opening it again starts over, and a reconnect seeds what is in the database now", %{
      a: a
    } do
      item = put_item(a, 0, 100)
      seed(a)
      :ok = WriteBehind.close_session(a.id)

      # Offline: written behind the old cache's back.
      {1, _} = Repo.update_all(from(i in InventoryItem, where: i.id == ^item.id), set: [slot: 7])

      assert [%{slot: 7}] = Inventory.seed_session(a.id)
      assert {:hit, [%{slot: 7}], _} = Tables.session_read(a.id, :inventory)
    end

    test "it ends with the process that owns it", %{a: a} do
      put_item(a, 0, 100)
      test = self()

      owner =
        spawn(fn ->
          Inventory.seed_session(a.id)
          send(test, :seeded)

          receive do
            :stop -> :ok
          end
        end)

      assert_receive :seeded, 5_000
      assert {:hit, _, _} = Tables.session_read(a.id, :inventory)

      ref = Process.monitor(owner)
      Process.exit(owner, :kill)
      assert_receive {:DOWN, ^ref, _, _, _}
      assert_eventually(fn -> Tables.session_read(a.id, :inventory) == :closed end)
    end

    test "a connection that was replaced does not close the session of the one that replaced it",
         %{a: a} do
      put_item(a, 0, 100)
      test = self()

      old =
        spawn(fn ->
          WriteBehind.open_session(a.id)
          send(test, :old_opened)

          receive do
            :close -> send(test, {:closed, WriteBehind.close_session(a.id)})
          end
        end)

      assert_receive :old_opened, 5_000
      Inventory.seed_session(a.id)
      send(old, :close)
      assert_receive {:closed, :ok}, 5_000

      assert {:hit, [%{item_id: 100}], _} = Tables.session_read(a.id, :inventory)
    end

    test "forget drops it too (a crash of the node)", %{a: a} do
      seed(a)
      Tables.forget(a.id)
      assert :closed = Tables.session_read(a.id, :inventory)
    end

    test "it is the character's own", %{a: a, b: b} do
      put_item(a, 0, 100)
      put_item(b, 0, 200)
      seed(a)
      assert :closed = Tables.session_read(b.id, :inventory)
      assert {:hit, [%{item_id: 100}], _} = Tables.session_read(a.id, :inventory)
    end
  end

  defp assert_eventually(fun, tries \\ 50) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("the condition never held")
      true -> Process.sleep(20) && assert_eventually(fun, tries - 1)
    end
  end

  defp start_writer(cid) do
    :ok = WriteBehind.enqueue(cid, :character, fn -> :ok end, what: "start the writer")
    :ok = WriteBehind.flush(cid)
    writer_pid(cid)
  end

  defp writer_pid(cid) do
    [{pid, _}] = Registry.lookup(WriteBehind.registry(), cid)
    pid
  end

  # -- versions: the race -------------------------------------------------------------------

  describe "the read-through race" do
    test "rows read just before a commit are not cached after it", %{a: a} do
      item = put_item(a, 0, 100)
      :ok = WriteBehind.open_session(a.id)

      # The reader: takes the version, reads the database ...
      assert {:miss, version} = WriteBehind.session_read(a.id, :inventory)
      old_rows = Inventory.get_items(a.id)
      assert [%{slot: 0}] = old_rows

      # ... a commit lands and invalidates ...
      {:ok, _} = Inventory.apply_changes([{:place, item, :bag, 5}])

      # ... and only then the reader writes what it read.
      assert :stale = WriteBehind.session_fill(a.id, :inventory, version, old_rows)

      assert {:miss, _} = Tables.session_read(a.id, :inventory)
      assert {:session, [%{slot: 5}], _} = Inventory.load_items(a.id)
      assert_fresh(a)
    end

    test "a fill that was read before an invalidation does not land after it", %{a: a} do
      put_item(a, 0, 100)
      :ok = WriteBehind.open_session(a.id)
      {:miss, version} = WriteBehind.session_read(a.id, :inventory)

      :ok = WriteBehind.invalidate(a.id, :inventory)

      assert :stale = WriteBehind.session_fill(a.id, :inventory, version, [])
      assert {:miss, newer} = Tables.session_read(a.id, :inventory)
      assert newer != version
    end

    test "a fill lands once, and does not replace what a commit put", %{a: a} do
      put_item(a, 0, 100)
      :ok = WriteBehind.open_session(a.id)
      {:miss, version} = WriteBehind.session_read(a.id, :inventory)

      assert :ok = WriteBehind.session_fill(a.id, :inventory, version, [:first])
      assert :stale = WriteBehind.session_fill(a.id, :inventory, version, [:second])
      assert {:hit, [:first], ^version} = Tables.session_read(a.id, :inventory)
    end

    test "a put lands when nothing was written since it was loaded, and changes the version", %{
      a: a
    } do
      put_item(a, 0, 100)
      seed(a)
      {:hit, _, version} = Tables.session_read(a.id, :inventory)

      assert :ok = WriteBehind.session_put(a.id, :inventory, version, [:told])
      assert {:hit, [:told], newer} = Tables.session_read(a.id, :inventory)
      assert newer != version
    end

    test "a put built from an entry that changed since invalidates instead", %{a: a} do
      put_item(a, 0, 100)
      seed(a)
      {:hit, _, version} = Tables.session_read(a.id, :inventory)

      # Another process committed in between.
      assert :ok = WriteBehind.session_put(a.id, :inventory, version, [:theirs])
      assert :stale = WriteBehind.session_put(a.id, :inventory, version, [:mine])

      assert {:miss, _} = Tables.session_read(a.id, :inventory)
    end

    test "a put without a version (a model not read from the cache) invalidates", %{a: a} do
      put_item(a, 0, 100)
      seed(a)
      assert :stale = WriteBehind.session_put(a.id, :inventory, nil, [:told])
      assert {:miss, _} = Tables.session_read(a.id, :inventory)
    end

    test "after readers and writers race, the cache and the database agree", %{a: a} do
      put_item(a, 0, 100, %{quantity: 1, max_stack: 1_000_000})
      seed(a)

      writer =
        Task.async(fn ->
          for _ <- 1..20 do
            [item] = rows(a.id)
            {:ok, _} = Inventory.apply_changes([{:quantity, item, item.quantity + 1}])
          end

          :done
        end)

      readers =
        for _ <- 1..3 do
          Task.async(fn ->
            for _ <- 1..40, do: Inventory.load_items(a.id)
            :done
          end)
        end

      for task <- [writer | readers], do: assert(Task.await(task, 30_000) == :done)

      assert_fresh(a)
      assert [%{quantity: 21}] = rows(a.id)
    end
  end

  # -- every write leaves the cache empty or right ------------------------------------------

  describe "every context function that writes items drops the cache" do
    setup %{a: a} do
      one = put_item(a, 0, 100, %{quantity: 5, max_stack: 20})
      two = put_item(a, 1, 100, %{quantity: 4, max_stack: 20})
      three = put_item(a, 2, 200)
      seed(a)
      {:ok, one: one, two: two, three: three}
    end

    @paths ~w(place quantity max_stack durability attrs delete insert add_item remove_item
              remove_item_at move_item swap_items stack_items split_stack set_durabilities
              set_imbuement_progress)a

    for path <- @paths do
      test "#{path}", %{a: a} = context do
        assert {:hit, _, version} = Tables.session_read(a.id, :inventory)
        assert {:ok, _} = write(unquote(path), context)

        # The cache was dropped (a new version, nothing cached) ...
        assert {:miss, newer} = Tables.session_read(a.id, :inventory)
        assert newer != version
        # ... and the next read is what the database has.
        assert_fresh(a)
      end
    end

    test "apply_changes with session: :keep leaves the cache alone (the write-behind job)", %{
      a: a,
      one: one
    } do
      {:hit, _, version} = Tables.session_read(a.id, :inventory)
      assert {:ok, _} = Inventory.apply_changes([{:quantity, one, 2}], session: :keep)
      assert {:hit, _, ^version} = Tables.session_read(a.id, :inventory)
    end

    test "a trade drops the cache of both characters", %{a: a, b: b, one: one} do
      put_item(b, 0, 500)
      seed(b)
      {:hit, _, va} = Tables.session_read(a.id, :inventory)
      {:hit, _, vb} = Tables.session_read(b.id, :inventory)

      assert {:ok, _} =
               Trades.execute(
                 %{character_id: a.id, item_ids: [one.id]},
                 %{character_id: b.id, item_ids: []}
               )

      assert {:miss, na} = Tables.session_read(a.id, :inventory)
      assert {:miss, nb} = Tables.session_read(b.id, :inventory)
      assert na != va and nb != vb
      assert_fresh(a)
      assert_fresh(b)
      assert Enum.any?(rows(b.id), &(&1.id == one.id))
    end

    test "a refused trade leaves the database as it was, and the cache is right", %{
      a: a,
      b: b,
      one: one
    } do
      seed(b)

      assert {:error, {:item_missing, _, _}} =
               Trades.execute(
                 %{character_id: a.id, item_ids: [one.id + 10_000]},
                 %{character_id: b.id, item_ids: []}
               )

      assert_fresh(a)
      assert_fresh(b)
    end
  end

  defp write(:place, %{one: one}), do: Inventory.apply_changes([{:place, one, :bag, 9}])
  defp write(:quantity, %{one: one}), do: Inventory.apply_changes([{:quantity, one, 2}])
  defp write(:max_stack, %{one: one}), do: Inventory.apply_changes([{:max_stack, one, 30}])
  defp write(:durability, %{one: one}), do: Inventory.apply_changes([{:durability, one, 40}])
  defp write(:attrs, %{one: one}), do: Inventory.apply_changes([{:attrs, one, %{charges: 3}}])
  defp write(:delete, %{one: one}), do: Inventory.apply_changes([{:delete, one}])

  defp write(:insert, %{a: a}) do
    Inventory.apply_changes([
      {:insert, %{character_id: a.id, item_id: 300, container_type: :bag, slot: 10, quantity: 1}}
    ])
  end

  defp write(:add_item, %{a: a}), do: Inventory.add_item(a.id, 100, 3, %{max_stack: 20})
  defp write(:remove_item, %{a: a}), do: Inventory.remove_item(a.id, 100, 6)
  defp write(:remove_item_at, %{a: a}), do: Inventory.remove_item_at(a.id, :bag, 0, 2)
  defp write(:move_item, %{three: three}), do: Inventory.move_item(three, :bag, 0, 12)
  defp write(:swap_items, %{one: one, three: three}), do: Inventory.swap_items(one, three)
  defp write(:stack_items, %{one: one, two: two}), do: Inventory.stack_items(one, two)
  defp write(:split_stack, %{one: one}), do: Inventory.split_stack(one, 2, :bag, 0, 14)

  defp write(:set_durabilities, %{one: one, three: three}),
    do: Inventory.set_durabilities([{one.id, 50}, {three.id, 20}])

  defp write(:set_imbuement_progress, %{three: three}),
    do: Inventory.set_imbuement_progress(three.id, 2)

  # -- inside a caller's transaction --------------------------------------------------------

  describe "a write inside a caller's transaction" do
    setup %{a: a} do
      one = put_item(a, 0, 100, %{quantity: 5, max_stack: 20})
      seed(a)
      {:ok, one: one}
    end

    test "drops the cache when the transaction has ended, not before", %{a: a, one: one} do
      {:hit, _, version} = Tables.session_read(a.id, :inventory)

      {:ok, :done} =
        Repo.transaction(fn ->
          {:ok, _} = Inventory.apply_changes([{:quantity, one, 2}])
          # Others still read the committed state; they do not see this one's uncommitted rows.
          assert {:hit, [%{quantity: 5}], ^version} = Tables.session_read(a.id, :inventory)
          :done
        end)

      assert {:miss, newer} = Tables.session_read(a.id, :inventory)
      assert newer != version
      assert_fresh(a)
    end

    test "the transaction itself reads the database, which has its own writes", %{a: a, one: one} do
      {:ok, :done} =
        Repo.transaction(fn ->
          {:ok, _} = Inventory.apply_changes([{:quantity, one, 2}])
          assert :closed = Inventory.load_items(a.id)
          assert [%{quantity: 2}] = Inventory.get_items(a.id)
          :done
        end)
    end

    test "a transaction that rolls back also ends with a dropped cache (it is harmless)", %{
      a: a,
      one: one
    } do
      assert {:error, :nope} =
               Repo.transaction(fn ->
                 {:ok, _} = Inventory.apply_changes([{:quantity, one, 2}])
                 Repo.rollback(:nope)
               end)

      assert {:miss, _} = Tables.session_read(a.id, :inventory)
      assert_fresh(a)
      assert [%{quantity: 5}] = rows(a.id)
    end

    test "a nested transaction waits for the outermost", %{a: a, one: one} do
      {:hit, _, version} = Tables.session_read(a.id, :inventory)

      {:ok, :done} =
        Repo.transaction(fn ->
          {:ok, _} = Repo.transaction(fn -> Inventory.apply_changes([{:quantity, one, 2}]) end)
          assert {:hit, _, ^version} = Tables.session_read(a.id, :inventory)
          :done
        end)

      assert {:miss, _} = Tables.session_read(a.id, :inventory)
    end
  end

  describe "Repo.after_transaction/1" do
    test "runs at once outside a transaction" do
      Repo.after_transaction(fn -> send(self(), :ran) end)
      assert_received :ran
    end

    test "waits for the outermost transaction, and runs in order" do
      {:ok, _} =
        Repo.transaction(fn ->
          Repo.after_transaction(fn -> send(self(), 1) end)

          Repo.transaction(fn -> Repo.after_transaction(fn -> send(self(), 2) end) end)

          refute_received 1
          refute_received 2
        end)

      assert_received 1
      assert_received 2
      refute Repo.transacting?()
    end

    @tag capture_log: true
    test "runs after a raise too, and a failing callback does not stop the others" do
      assert_raise RuntimeError, fn ->
        Repo.transaction(fn ->
          Repo.after_transaction(fn -> raise "callback" end)
          Repo.after_transaction(fn -> send(self(), :second) end)
          raise "boom"
        end)
      end

      assert_received :second
      refute Repo.transacting?()
    end
  end
end
