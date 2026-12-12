defmodule BezgelorWorld.Marketplace.CommoditySatchelRaceTest do
  @moduledoc """
  Review 4, finding C2: a commodity sell order that takes units from the supply satchel must
  take the character lock every other satchel spender takes
  (`BezgelorDb.Tradeskills.lock_character!/1`: crafting, salvage, satchel moves, plug payment,
  the quest turn-in `Quest.ItemRewards`). Real concurrency: two processes on their own database
  connections (the sandbox is in auto mode for this module; the rows are committed, then
  deleted). A quest turn-in holds the lock and has taken 10 of 100 Iron Chunks, uncommitted,
  while a 20-unit sell order arrives: the satchel must end at 70, not 80 (10 units duplicated).
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Account, Character, MarketOrder}
  alias BezgelorDb.Tradeskills, as: Satchel
  alias BezgelorProtocol.Packets.World.ServerCommodityOrderResult
  alias BezgelorWorld.Marketplace

  @moduletag :database
  @moduletag timeout: 120_000

  # Iron Chunk: Item2 81821, TradeskillMaterial 165.
  @iron 81_821
  @iron_material 165

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    realms_before = Repo.all(from(r in BezgelorDb.Schema.Realm, select: r.id))
    p = BezgelorWorld.MailFixtures.player("Racer")

    on_exit(fn ->
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
      id = p.character.id
      Repo.delete_all(from(o in MarketOrder, where: o.character_id == ^id))
      Repo.delete_all(from(l in BezgelorDb.Schema.MailLog, where: l.recipient_id == ^id))
      Repo.delete_all(from(c in Character, where: c.id == ^id))
      Repo.delete_all(from(a in Account, where: a.id == ^p.account.id))
      Repo.delete_all(from(r in BezgelorDb.Schema.Realm, where: r.id not in ^realms_before))
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    {:ok, p: p}
  end

  # Until some backend of this database waits on a lock (the sell order, blocked by the turn-in).
  defp await_lock_wait(deadline) do
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      n > 0 -> :ok
      System.monotonic_time(:millisecond) > deadline -> flunk("the sell order never waited on a lock")
      true -> Process.sleep(20) && await_lock_wait(deadline)
    end
  end

  test "a sell order during a quest turn-in that took satchel units duplicates nothing", %{p: p} do
    id = p.character.id
    Satchel.put_satchel(id, %{@iron_material => 100})
    test = self()

    # The turn-in, as Quest.ItemRewards takes satchel units: lock, read, write, then hold the commit.
    turn_in =
      Task.async(fn ->
        Repo.transaction(fn ->
          Satchel.lock_character!(id)
          have = Map.get(Satchel.satchel(id), @iron_material, 0)
          Satchel.put_satchel(id, %{@iron_material => have - 10})
          send(test, :taken)

          receive do
            :commit -> :ok
          after
            30_000 -> Repo.rollback(:timeout)
          end
        end)
      end)

    assert_receive :taken, 10_000

    order =
      Task.async(fn ->
        Marketplace.place_order(
          %{character_id: id, character_name: p.character.name, account_id: p.account.id, access?: fn _ -> true end},
          %{order_id: 0, item_id: @iron, quantity: 20, price_per_unit: 1_000, price: 20_000, buy?: false,
            force_immediate?: false, listed_at: 0, expires_at: 0}
        )
      end)

    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    send(turn_in.pid, :commit)
    assert {:ok, :ok} = Task.await(turn_in, 30_000)

    assert %ServerCommodityOrderResult{result: :ok} =
             Enum.find(Task.await(order, 30_000), &match?(%ServerCommodityOrderResult{}, &1))

    # 100 - 10 (turn-in) - 20 (order) = 70.
    assert Map.get(Satchel.satchel(id), @iron_material, 0) == 70
  end
end
