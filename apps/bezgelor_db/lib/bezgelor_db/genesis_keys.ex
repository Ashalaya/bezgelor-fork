defmodule BezgelorDb.GenesisKeys do
  @moduledoc """
  Exchanges the first Genesis Keys (42222, 42223) for the later one, once, by the owner's side.

  The four Elder Gem vendors sold the first keys, which the client marks as deprecated. Retail did the
  same exchange: "The Genesis Key will be updated to a new version" (patch notes of 28 September 2015),
  and took the key off those vendors on 30 March 2016.

  Only the item id of a row changes: it stays the same row, with its owner, its place in the bags or
  the bank, its binding and everything else. A key with imbuement steps done is left alone and
  reported (the later key has other steps), and so is one whose owner has no side.

  `BezgelorDb.Release.swap_genesis_keys/1` runs it from a release.
  """

  import Ecto.Query

  alias BezgelorDb.{Inventory, Repo, WornCache, WriteBehind}
  alias BezgelorDb.Schema.{Character, InventoryItem}

  @first_keys [42_222, 42_223]
  @exile 167
  @dominion 166
  # Quest2Reward: The Genesis Key 10498 (Exile) gives 83766, its twin 10499 (Dominion) 83765.
  @later_key %{@exile => 83_766, @dominion => 83_765}

  @type change :: %{
          id: integer(),
          character_id: integer(),
          from: integer(),
          to: integer(),
          place: {atom(), integer(), integer()}
        }

  @doc "What `swap/0` would do: the changes, and the rows it leaves alone with the reason."
  @spec plan() :: %{changes: [change()], left: [{integer(), atom()}]}
  def plan do
    {changes, left} =
      from(i in InventoryItem,
        join: c in Character,
        on: c.id == i.character_id,
        where: i.item_id in @first_keys,
        order_by: i.id,
        select: {i, c.faction_id}
      )
      |> Repo.all()
      |> Enum.map(&planned/1)
      |> Enum.split_with(&is_map/1)

    %{changes: changes, left: left}
  end

  defp planned({%{imbuement_progress: done} = item, _side}) when done not in [0, nil],
    do: {item.id, :steps_done}

  defp planned({item, side}) when is_map_key(@later_key, side) do
    %{
      id: item.id,
      character_id: item.character_id,
      from: item.item_id,
      to: Map.fetch!(@later_key, side),
      place: {item.container_type, item.bag_index, item.slot}
    }
  end

  defp planned({item, _side}), do: {item.id, :no_side}

  @doc "Exchange the keys: the changes made. A second run finds none left and changes nothing."
  @spec swap() :: {:ok, [change()]} | {:error, term()}
  def swap, do: write(plan().changes)

  @doc """
  Undo `swap/0`: `done` is what it returned, as `{row id, from, to}` or its changes. A row that no
  longer holds the key it was given is left alone.
  """
  @spec undo([change() | {integer(), integer(), integer()}]) ::
          {:ok, [change()]} | {:error, term()}
  def undo(done) do
    back =
      Map.new(done, fn
        {id, from, to} -> {id, {to, from}}
        %{id: id, from: from, to: to} -> {id, {to, from}}
      end)

    ids = Map.keys(back)

    changes =
      for item <- Repo.all(from(i in InventoryItem, where: i.id in ^ids, order_by: i.id)),
          {now, before} = back[item.id],
          item.item_id == now,
          before in @first_keys,
          do: %{
            id: item.id,
            character_id: item.character_id,
            from: now,
            to: before,
            place: {item.container_type, item.bag_index, item.slot}
          }

    write(changes)
  end

  defp write([]), do: {:ok, []}

  defp write(changes) do
    owners = changes |> Enum.map(& &1.character_id) |> Enum.uniq()

    WriteBehind.transaction(owners, fn ->
      now = DateTime.utc_now(:second)

      done =
        Enum.filter(changes, fn %{id: id, from: from, to: to} ->
          {count, _} =
            Repo.update_all(
              from(i in InventoryItem, where: i.id == ^id and i.item_id == ^from),
              set: [item_id: to, updated_at: now]
            )

          count == 1
        end)

      Inventory.items_changed(owners)
      Repo.after_transaction(fn -> Enum.each(owners, &WornCache.invalidate/1) end)
      done
    end)
  end
end
