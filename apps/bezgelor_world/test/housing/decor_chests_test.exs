defmodule BezgelorWorld.Housing.DecorChestsTest do
  @moduledoc """
  Housing decor chests (Item2Type 451) opened from the bags with a right-click (ClientItemUseLootBag): a chest
  with a source gives its decor to the residence's crate, any other item to the bags and an account item to the
  account inventory (`priv/data/decor_chests.json`, `BezgelorWorld.Crafting.LootBags`). A chest whose decor the
  crate has no room for stays in the bags.
  """
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.{AccountItems, Repo}
  alias BezgelorDb.Schema.ResidenceDecor
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{Housing, Inventory}
  alias BezgelorWorld.Crafting.Salvage

  @quaint 41_983
  # Its five pieces as the archived Jabbithole page lists them: Wooden Bed 21557, Pine Tree (Wide) 15331,
  # Round Rug (Red and Blue) 30760, Round Table (Wooden) 30593, Sofa Bench (Blue) 30615, by HousingDecorInfo id
  @quaint_decor [27, 37, 168, 271, 517]
  @exile_train 89_007
  @exile_train_decor [3151, 3152]
  @feretory 38_317
  @shardspire_unlock 86_684
  @shardspire_account_item 907
  @decor_bag 83_616
  @outdoor_set 41_985
  @spring_fencing 86_899
  # Flowering vines and arbors 86671-86676, white picket fence 86677-86681, by HousingDecorInfo id
  @spring_fencing_decor Enum.to_list(3065..3075)

  setup do
    {account, character} = account_with_character(level: 50)

    %{
      account_id: account.id,
      c: %{id: character.id, name: character.name, level: 50},
      cid: character.id
    }
  end

  defp give(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1)
    {:ok, _} = Inventory.commit(model)
    item(cid, item_id)
  end

  defp item(cid, item_id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp open(c, %{location: location, index: index, id: guid}, opts \\ []) do
    case Keyword.get(opts, :rand) do
      nil -> Salvage.use_item(c, %{location: location, bag_index: index, item_guid: guid})
      rand -> Salvage.salvage(c, guid, rand: rand)
    end
  end

  defp crated(cid) do
    case Housing.residence_of(cid) do
      nil ->
        []

      %{id: rid} ->
        Repo.all(
          from(d in ResidenceDecor,
            where: d.residence_id == ^rid and d.decor_type == 0,
            select: d.decor_info_id
          )
        )
        |> Enum.sort()
    end
  end

  defp told(packets),
    do: for(%ServerChat{text: text} <- packets, text =~ "sent to your crate", do: text)

  test "a furniture set gives its five pieces to the crate, none to the bags, and says so in chat",
       %{c: c, cid: cid} do
    chest = give(cid, @quaint)
    before = cid |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id) |> Enum.sort()

    assert {:ok, packets, []} = open(c, chest)

    assert count(cid, @quaint) == 0
    assert crated(cid) == @quaint_decor

    assert cid |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id) |> Enum.sort() ==
             before -- [@quaint]

    assert length(told(packets)) == 5
    assert "Wooden Bed sent to your crate." in told(packets)
  end

  test "a Train Set (Exile) gives its two Exile pieces", %{c: c, cid: cid} do
    assert {:ok, _packets, []} = open(c, give(cid, @exile_train))
    assert crated(cid) == @exile_train_decor
  end

  test "the Feretory gives one piece by its weight: decor to the crate, or a FABkit to the bags",
       %{c: c, cid: cid} do
    %{open: :one, contents: contents} = BezgelorData.Store.decor_chest(@feretory)
    total = contents |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    # The first FABkit of the list, and the roll that lands on it
    {before, [{fabkit, weight} | _]} =
      Enum.split_while(contents, fn {id, _} -> BezgelorData.Housing.item_decor(id) != nil end)

    point = ((before |> Enum.map(&elem(&1, 1)) |> Enum.sum()) + weight / 2) / total

    assert {:ok, _packets, [{^fabkit, 1}]} = open(c, give(cid, @feretory), rand: fn -> point end)
    assert count(cid, fabkit) == 1
    assert crated(cid) == []

    # The lowest roll lands on the first item, a decor piece
    {first, _} = hd(contents)
    assert BezgelorData.Housing.item_decor(first) != nil
    assert {:ok, _packets, []} = open(c, give(cid, @feretory), rand: fn -> 0.0 end)
    assert crated(cid) == [BezgelorData.Housing.item_decor(first)]
    assert count(cid, @feretory) == 0
  end

  test "the Shardspire Canyon FABKit Unlock gives its FABkit in the account inventory", %{
    c: c,
    cid: cid,
    account_id: account_id
  } do
    assert {:ok, _packets, []} = open(c, give(cid, @shardspire_unlock))
    assert count(cid, @shardspire_unlock) == 0
    assert [%{account_item_id: @shardspire_account_item}] = AccountItems.list(account_id)
  end

  test "a chest is kept when the crate has no room for its decor", %{c: c, cid: cid} do
    previous = Application.get_env(:bezgelor_world, :housing_owned_decor_limit)
    Application.put_env(:bezgelor_world, :housing_owned_decor_limit, 4)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :housing_owned_decor_limit, previous),
        else: Application.delete_env(:bezgelor_world, :housing_owned_decor_limit)
    end)

    assert {:error, :crate_full} = open(c, give(cid, @quaint))
    assert count(cid, @quaint) == 1
    assert crated(cid) == []
  end

  test "the Housing Decor Bag gives three different items of the Feretory's list", %{
    c: c,
    cid: cid
  } do
    %{open: :one, picks: 3, contents: contents} = BezgelorData.Store.decor_chest(@decor_bag)

    # The lowest roll each time lands on the first item not yet given
    given = contents |> Enum.take(3) |> Enum.map(&elem(&1, 0))
    {decor, other} = Enum.split_with(given, &(BezgelorData.Housing.item_decor(&1) != nil))

    assert {:ok, _packets, yield} = open(c, give(cid, @decor_bag), rand: fn -> 0.0 end)
    assert count(cid, @decor_bag) == 0
    assert crated(cid) == decor |> Enum.map(&BezgelorData.Housing.item_decor/1) |> Enum.sort()
    assert Enum.sort(yield) == other |> Enum.map(&{&1, 1}) |> Enum.sort()
  end

  test "the Outdoor Furniture Set gives five different landscape pieces to the crate", %{
    c: c,
    cid: cid
  } do
    %{open: :one, picks: 5, contents: contents} = BezgelorData.Store.decor_chest(@outdoor_set)

    first_five =
      contents |> Enum.take(5) |> Enum.map(&BezgelorData.Housing.item_decor(elem(&1, 0)))

    assert {:ok, packets, []} = open(c, give(cid, @outdoor_set), rand: fn -> 0.0 end)
    assert crated(cid) == Enum.sort(first_five)
    assert crated(cid) |> Enum.uniq() |> length() == 5
    assert length(told(packets)) == 5
  end

  test "the Spring Fencing Decor Bag gives its fence, vines and arbors", %{c: c, cid: cid} do
    assert {:ok, _packets, []} = open(c, give(cid, @spring_fencing))
    assert crated(cid) == @spring_fencing_decor
  end

  test "every decor chest opens" do
    chests = for %{id: id} <- BezgelorData.items_by_type(451), do: id

    assert chests != []
    assert Enum.reject(chests, &BezgelorData.Store.decor_chest/1) == []
  end
end
