defmodule BezgelorDb.Costumes do
  @moduledoc """
  Costumes (NexusForever `CostumeManager`, `AccountCostumeManager` models).

  Account: the costume items an account has unlocked for its wardrobe
  (`account_costume_unlocks`, Item2 ids), shared by all its characters.

  Character: up to 12 saved costumes, each with a visibility mask and seven
  pieces (Chest, Legs, Head, Shoulder, Feet, Hands, Weapon: an Item2 id and
  packed dye ramps), and which one is worn (`characters.active_costume_index`,
  -1 for none).

  The rules (what may be saved, the cooldown, the cost) are in
  `BezgelorWorld.Appearance.Costumes`; this module only stores.
  """

  import Ecto.Query

  alias BezgelorDb.{Repo, WornCache}
  alias BezgelorDb.Schema.{AccountCostumeUnlock, Character, CharacterCostume, CharacterCostumeItem}

  @type costume :: %{
          index: non_neg_integer(),
          visibility_mask: non_neg_integer(),
          items: %{non_neg_integer() => %{item2_id: non_neg_integer(), dye_data: non_neg_integer()}}
        }

  # -- account unlocks ---------------------------------------------------------------

  @doc "The Item2 ids an account has unlocked, ascending."
  @spec unlocked_items(integer()) :: [integer()]
  def unlocked_items(account_id) do
    AccountCostumeUnlock
    |> where([u], u.account_id == ^account_id)
    |> order_by([u], u.item_id)
    |> select([u], u.item_id)
    |> Repo.all()
  end

  @doc "Number of items an account has unlocked."
  @spec unlock_count(integer()) :: non_neg_integer()
  def unlock_count(account_id) do
    AccountCostumeUnlock |> where([u], u.account_id == ^account_id) |> Repo.aggregate(:count)
  end

  @doc "Has the account unlocked this item?"
  @spec unlocked?(integer(), integer()) :: boolean()
  def unlocked?(account_id, item_id) do
    AccountCostumeUnlock |> where([u], u.account_id == ^account_id and u.item_id == ^item_id) |> Repo.exists?()
  end

  @doc "Unlock an item. `:already` when the account had it."
  @spec unlock_item(integer(), integer()) :: :ok | :already
  def unlock_item(account_id, item_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      Repo.insert_all(
        AccountCostumeUnlock,
        [%{account_id: account_id, item_id: item_id, inserted_at: now}],
        on_conflict: :nothing,
        conflict_target: [:account_id, :item_id]
      )

    if count == 1, do: :ok, else: :already
  end

  @doc "Forget an unlocked item. Returns how many rows went (0: it wasn't unlocked)."
  @spec forget_item(integer(), integer()) :: non_neg_integer()
  def forget_item(account_id, item_id) do
    {n, _} =
      AccountCostumeUnlock
      |> where([u], u.account_id == ^account_id and u.item_id == ^item_id)
      |> Repo.delete_all()

    n
  end

  # -- character costumes ------------------------------------------------------------

  @doc "All of a character's saved costumes, by index."
  @spec list(integer()) :: [costume()]
  def list(character_id) do
    costumes =
      CharacterCostume
      |> where([c], c.character_id == ^character_id)
      |> order_by([c], c.index)
      |> Repo.all()

    items =
      CharacterCostumeItem
      |> where([i], i.character_id == ^character_id)
      |> Repo.all()
      |> Enum.group_by(& &1.costume_index)

    Enum.map(costumes, fn c -> build(c, Map.get(items, c.index, [])) end)
  end

  @doc "One saved costume, or nil."
  @spec get(integer(), integer()) :: costume() | nil
  def get(character_id, index) do
    case Repo.get_by(CharacterCostume, character_id: character_id, index: index) do
      nil ->
        nil

      costume ->
        items =
          CharacterCostumeItem
          |> where([i], i.character_id == ^character_id and i.costume_index == ^index)
          |> Repo.all()

        build(costume, items)
    end
  end

  @doc """
  Save (create or replace) a costume. `items` maps the costume slot (0-6) to
  `%{item2_id, dye_data}`; slots not named are saved empty.
  """
  @spec save(integer(), integer(), non_neg_integer(), %{integer() => map()}) :: {:ok, costume()}
  def save(character_id, index, visibility_mask, items) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {:ok, _} =
      Repo.transaction(fn ->
        Repo.insert_all(
          CharacterCostume,
          [
            %{
              character_id: character_id,
              index: index,
              visibility_mask: visibility_mask,
              inserted_at: now,
              updated_at: now
            }
          ],
          on_conflict: {:replace, [:visibility_mask, :updated_at]},
          conflict_target: [:character_id, :index]
        )

        rows =
          for slot <- 0..6 do
            piece = Map.get(items, slot, %{})

            %{
              character_id: character_id,
              costume_index: index,
              slot: slot,
              item2_id: Map.get(piece, :item2_id, 0),
              dye_data: Map.get(piece, :dye_data, 0),
              inserted_at: now,
              updated_at: now
            }
          end

        Repo.insert_all(CharacterCostumeItem, rows,
          on_conflict: {:replace, [:item2_id, :dye_data, :updated_at]},
          conflict_target: [:character_id, :costume_index, :slot]
        )
      end)

    WornCache.invalidate(character_id, :costume)
    {:ok, get(character_id, index)}
  end

  @doc """
  Delete a saved costume. A worn costume is taken off first (the active index
  becomes -1). Returns how many costumes went.
  """
  @spec delete(integer(), integer()) :: non_neg_integer()
  def delete(character_id, index) do
    {:ok, n} =
      Repo.transaction(fn ->
        CharacterCostumeItem
        |> where([i], i.character_id == ^character_id and i.costume_index == ^index)
        |> Repo.delete_all()

        {n, _} =
          CharacterCostume
          |> where([c], c.character_id == ^character_id and c.index == ^index)
          |> Repo.delete_all()

        Character
        |> where([c], c.id == ^character_id and c.active_costume_index == ^index)
        |> Repo.update_all(set: [active_costume_index: -1])

        n
      end)

    WornCache.invalidate(character_id, :costume)
    n
  end

  @doc "Delete all of a character's costumes (admin); nothing is worn afterwards."
  @spec delete_all(integer()) :: non_neg_integer()
  def delete_all(character_id) do
    {:ok, n} =
      Repo.transaction(fn ->
        CharacterCostumeItem |> where([i], i.character_id == ^character_id) |> Repo.delete_all()
        {n, _} = CharacterCostume |> where([c], c.character_id == ^character_id) |> Repo.delete_all()
        Character |> where([c], c.id == ^character_id) |> Repo.update_all(set: [active_costume_index: -1])
        n
      end)

    WornCache.invalidate(character_id, :costume)
    n
  end

  @doc "The worn costume's index, -1 when none."
  @spec active_index(integer()) :: integer()
  def active_index(character_id) do
    Character
    |> where([c], c.id == ^character_id)
    |> select([c], c.active_costume_index)
    |> Repo.one()
    |> Kernel.||(-1)
  end

  @doc "Wear a costume (-1 takes the costume off)."
  @spec set_active(integer(), integer()) :: :ok
  def set_active(character_id, index) do
    Character |> where([c], c.id == ^character_id) |> Repo.update_all(set: [active_costume_index: index])
    WornCache.invalidate(character_id, :costume)
  end

  @doc "The worn costume with its pieces, or nil."
  @spec active(integer()) :: costume() | nil
  def active(character_id) do
    case active_index(character_id) do
      index when index >= 0 -> get(character_id, index)
      _ -> nil
    end
  end

  defp build(%CharacterCostume{} = costume, items) do
    %{
      index: costume.index,
      visibility_mask: costume.visibility_mask,
      items: Map.new(items, &{&1.slot, %{item2_id: &1.item2_id, dye_data: &1.dye_data}})
    }
  end
end
