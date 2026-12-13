defmodule BezgelorWorld.Sweep.BoxSweepTest do
  @moduledoc """
  The box sweep: creates every box of `BezgelorWorld.Items.Openability` in a test character's bags,
  uses it the way the client does and records what happened. It is the proof behind the audit table:
  the static table says which boxes the code claims to open, the sweep says which ones open.

  Loot bags and salvage containers go through ClientItemUseLootBag (`TradeskillHandler`); spell items
  go through ClientItemUse (`ItemUseHandler`, a real zone instance and the caster). Results per item:

    * `opened`: the item was used up and it gave what a rule names (loot bag contents, or a spell that ran)
    * `default_roll`: a container was used up for a roll of crafting materials (the box is lost, the
      contents are not what it holds)
      (by design for supply bags 212, scrap boxes 199 and carcasses 400-403: the generic designed roll)
    * `refused`: the order was answered with an error and the item stays
    * `no_effect`: the order was answered without an error and nothing changed

  Opt-in (`--include sweep`). Environment:

    * `BOX_SWEEP_OUT`: the JSON lines report path (default `tmp/box_sweep.jsonl` under the app; delete it before a run;
      `test/sweep/box_sweep_summary.py` prints the table)
    * `BOX_SWEEP_SPELL_SAMPLE`: spell items per kind (default 12; `all` for every one, which takes long)
    * `BOX_SWEEP_ONLY`: `bags`, `spells` or both (default)

      cd apps/bezgelor_world && ../../scripts/limited.sh mix test test/sweep/box_sweep_test.exs --include sweep
  """
  use BezgelorDb.DataCase

  @moduletag :sweep
  @moduletag timeout: :infinity

  import Ecto.Query

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Crafting.LootBags
  alias BezgelorWorld.Handler.{ItemUseHandler, TradeskillHandler}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Items.Openability
  alias BezgelorWorld.SupplySatchel
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  setup do
    {:ok, account} = Accounts.create_account("boxsweep#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "BoxRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Sweeper#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1,
        level: 50
      })

    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "BoxSweep"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)
    entity = %Entity{guid: guid, type: :player, name: character.name, level: 50, position: {0.0, 0.0, 0.0}}
    :ok = Instance.enter({world_id, 1}, entity, Map.put(character, :appearance, nil), fake_connection())

    session = %{character_id: character.id, character: character, world_id: world_id, instance_id: 1, entity_guid: guid}
    {:ok, character: character, session: session}
  end

  # One test per slice of the item list: a sandbox owner lives 120 seconds, and the whole list takes longer.
  @slices 48

  for slice <- 0..(@slices - 1) do
    test "sweep slice #{slice}", %{character: character, session: session} do
      only = System.get_env("BOX_SWEEP_ONLY")
      sample = System.get_env("BOX_SWEEP_SPELL_SAMPLE") || "12"

      all = Openability.all()
      {spells, bags} = Enum.split_with(all, fn {_, c} -> c.mechanism == :item_spell end)

      spells =
        if sample == "all",
          do: spells,
          else: spells |> Enum.group_by(fn {_, c} -> c.kind end) |> Enum.flat_map(fn {_, rows} -> Enum.take(rows, String.to_integer(sample)) end)

      todo = (if only == "spells", do: [], else: bags) ++ (if only == "bags", do: [], else: spells)
      mine = for {row, i} <- Enum.with_index(todo), rem(i, @slices) == unquote(slice), do: row

      results = Enum.map(mine, fn {item_id, class} -> run_one(character, session, item_id, class) end)

      out = System.get_env("BOX_SWEEP_OUT") || Path.join(File.cwd!(), "tmp/box_sweep.jsonl")
      File.mkdir_p!(Path.dirname(out))
      File.write!(out, Enum.map(results, &[Jason.encode!(&1), "\n"]), [:append])
      IO.puts("slice #{unquote(slice)}: #{length(results)} items")
      assert true
    end
  end

  # -- one item ----------------------------------------------------------------------------------

  defp run_one(character, session, item_id, class) do
    reset(character.id)
    give(character.id, item_id)
    before_state = snapshot(character)

    {answer, sent} =
      case class.mechanism do
        :item_spell -> use_spell(session, item_id)
        :quest_start -> {:ok, []}
        _ -> use_bag(character, session, item_id)
      end

    kept = kept?(character.id, item_id)
    delta = diff(before_state, snapshot(character), item_id)

    outcome =
      cond do
        match?({:error, _}, answer) -> :refused
        kept and delta == %{} -> :no_effect
        kept -> :no_effect
        class.mechanism == :item_spell -> :opened
        LootBags.contents(item_id) != nil or BezgelorWorld.Crafting.QuestSalvage.contents(item_id) != nil -> :opened
        true -> :default_roll
      end

    %{item_id: item_id, mechanism: class.mechanism, kind: class.kind, outcome: outcome, answer: inspect(answer, limit: 4), gave: inspect(delta, limit: 8), packets: length(sent)}
  end

  defp use_bag(character, session, item_id) do
    guid = guid(character.id, item_id)
    ctx = %{character: %{id: character.id, name: character.name, level: 50}, session: session}
    answer = TradeskillHandler.run(ctx, :client_item_use_loot_bag, %{location: 1, bag_index: slot(character.id, item_id), item_guid: guid})
    {answer, []}
  rescue
    e -> {{:error, {:crash, Exception.message(e)}}, []}
  end

  defp use_spell(session, item_id) do
    state = %{session_data: session}
    drain()

    answer =
      try do
        ItemUseHandler.handle(item_use_packet(slot(session.character_id, item_id), System.unique_integer([:positive])), state)
      rescue
        e -> {:error, {:crash, Exception.message(e)}}
      end

    sent = wait_consumed(session.character_id, item_id, 3_500)
    {normalise(answer), sent}
  end

  # The handler answers {:ok, state}, {:ok, state, packets} or {:error, _}; a refused cast is `:ignore` packets
  defp normalise({:error, _} = e), do: e
  defp normalise(other), do: {:ok, other}

  defp wait_consumed(cid, item_id, ms) do
    until = System.monotonic_time(:millisecond) + ms
    wait_loop(cid, item_id, until, [])
  end

  defp wait_loop(cid, item_id, until, acc) do
    acc = acc ++ collect(100)

    cond do
      not kept?(cid, item_id) -> acc
      System.monotonic_time(:millisecond) >= until -> acc
      true -> wait_loop(cid, item_id, until, acc)
    end
  end

  # -- inventory ---------------------------------------------------------------------------------

  defp reset(cid) do
    Repo.delete_all(from i in InventoryItem, where: i.character_id == ^cid)
    Repo.delete_all(from s in "character_supply_satchel", where: s.character_id == ^cid)
    :ok
  end

  defp give(cid, item_id) do
    {:ok, _} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{character_id: cid, item_id: item_id, container_type: :bag, bag_index: 0, slot: 0, quantity: 1, max_stack: 99})
      |> Repo.insert()
  end

  defp items(cid), do: cid |> Inventory.load() |> Inventory.items()
  defp kept?(cid, item_id), do: Enum.any?(items(cid), &(&1.item_id == item_id))
  defp guid(cid, item_id), do: items(cid) |> Enum.find(&(&1.item_id == item_id)) |> Map.fetch!(:id)
  defp slot(cid, item_id), do: items(cid) |> Enum.find(&(&1.item_id == item_id)) |> Map.fetch!(:index)

  defp snapshot(character) do
    cid = character.id

    %{
      items: Enum.frequencies_by(items(cid), & &1.item_id),
      satchel: SupplySatchel.load(cid),
      currency: cid |> BezgelorDb.Inventory.get_or_create_currency() |> Map.take(BezgelorDb.Schema.CharacterCurrency.currency_fields()),
      account: BezgelorWorld.Account.Currencies.balances(BezgelorDb.Characters.get_character(cid).account_id)
    }
  end

  defp diff(a, b, item_id) do
    b_items = Map.update(b.items, item_id, 0, & &1)

    for {k, v} <- [items: {a.items, b_items}, satchel: {a.satchel, b.satchel}, currency: {a.currency, b.currency}, account: {a.account, b.account}],
        {x, y} = v,
        d = changes(x, y, item_id),
        d != %{},
        into: %{},
        do: {k, d}
  end

  defp changes(x, y, item_id) do
    for key <- Enum.uniq(Map.keys(x) ++ Map.keys(y)), key != item_id, Map.get(x, key, 0) != Map.get(y, key, 0), into: %{} do
      {key, Map.get(y, key, 0) - Map.get(x, key, 0)}
    end
  end

  # -- the zone ----------------------------------------------------------------------------------

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp item_use_packet(slot, casting_id) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(casting_id)
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(slot)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(0, 9)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp collect(ms) do
    until = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      receive do
        {:sent, op, _data} -> op
      after
        max(until - System.monotonic_time(:millisecond), 0) -> :done
      end
    end)
    |> Enum.take_while(&(&1 != :done))
  end

  defp drain, do: collect(10)
end
