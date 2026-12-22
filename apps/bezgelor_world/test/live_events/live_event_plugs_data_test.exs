defmodule BezgelorWorld.LiveEvents.PlugsDataTest do
  @moduledoc """
  The rows of `designed_live_event_plugs.json` (docs/design/live-events.md, "The city plugs"): the
  file is whole, a row that is not is refused rather than filled in, and a row's packet is a
  housing plug's with other numbers in it.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.LivePlugWire

  # The capital and the map its plugs are cut from.
  @maps %{51 => "Map\\Eastern51Plugs", 22 => "Map\\Western22Plugs"}

  # Metres a listed place may lie outside its district: props hang that far over a neighbour that stays bare.
  @overhang 16

  @good %{
    "world_id" => 51,
    "socket_id" => 1976,
    "plug_id" => 3245,
    "flags" => 63,
    "area" => [3520, -1760, 3776, -1568],
    "provenance" => "derived",
    "basis" => "a test"
  }

  defp file, do: read("designed_live_event_plugs.json")

  defp read(name) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> name)
    |> File.read!()
    |> Jason.decode!()
  end

  defp parse(entries), do: Plugs.parse(%{"events" => %{"winterfest" => %{"plugs" => entries}}})

  test "the committed file is whole: every row is read, and says where it comes from" do
    entries = for {_event, doc} <- file()["events"], entry <- doc["plugs"], do: entry
    assert entries != []

    {rows, errors} = Plugs.parse(file())
    assert errors == []

    assert length(for {_e, worlds} <- rows, {_w, rows} <- worlds, r <- rows, do: r) ==
             length(entries)

    for entry <- entries do
      assert entry["provenance"] in ["derived", "guess"], inspect(entry)
      assert is_binary(entry["basis"]) and entry["basis"] != "", inspect(entry)
    end
  end

  test "every committed plug is a plug world of its capital's plug map" do
    for {_event, worlds} <- elem(Plugs.parse(file()), 0),
        {world_id, rows} <- worlds,
        row <- rows do
      assert {:ok, world} = Store.get(:worlds, row.plug_id), "no World row #{row.plug_id}"
      assert {world.type, world.assetPath} == {4, @maps[world_id]}, inspect(row)
    end
  end

  # Not in this release: their units must move first (docs/design/live-events.md, "The city plugs").
  @undecorated [1972, 1973, 1975, 1977, 2294, 2297, 2299, 2302, 2303]

  test "no committed row is for a district whose people the plug would bury" do
    sockets =
      for {_e, worlds} <- elem(Plugs.parse(file()), 0),
          {_w, rows} <- worlds,
          r <- rows,
          do: r.socket_id

    assert sockets != []
    assert sockets -- @undecorated == sockets
  end

  test "each unit a committed row names is one unit of that event in that world, named once" do
    rows =
      for {event, worlds} <- elem(Plugs.parse(file()), 0),
          {w, rows} <- worlds,
          r <- rows,
          do: {event, w, r}

    named = for {event, world, row} <- rows, unit <- row.units, do: {event, world, unit}
    assert named != []
    assert Enum.uniq_by(named, fn {_, world, u} -> {world, u.creature_id, u.at} end) == named

    for {event, world, unit} <- named do
      defs =
        for d <- read("designed_live_event_spawns.json")["events"][event]["spawns"],
            d["world_id"] == world,
            do: d

      assert [_one] =
               Enum.filter(
                 defs,
                 &Plugs.unit?(unit, %{creature_id: &1["creature_id"], position: &1["position"]})
               ),
             "#{inspect(unit)} is not one row of #{event} in world #{world}"
    end
  end

  test "every committed row has its safe spots, worked out for its flags, and none leads into another place" do
    spots = SafeSpots.parse(read("designed_live_event_safe_spots.json"))

    rows =
      for {_e, worlds} <- elem(Plugs.parse(file()), 0), {_w, rows} <- worlds, r <- rows, do: r

    assert rows != []

    for %{socket_id: socket, world_id: world, flags: flags, area: area} <- rows do
      assert %{flags: ^flags, places: places} = spots.sockets[socket],
             "socket #{socket} has no list for flags #{flags}"

      assert places != %{}

      for {{ix, iz}, bands} <- places, {low, high, {x, y, z} = target} <- bands do
        assert low < high

        assert near_district?({ix, iz}, spots.cell, area),
               "socket #{socket}: the place at #{ix * spots.cell}, #{iz * spots.cell} is more than #{@overhang} m outside #{inspect(area)}"

        # All of a city's plugs are there together, so a free spot is free of every one of them.
        cell = {floor(x / spots.cell), floor(z / spots.cell)}

        other =
          for %{socket_id: id, world_id: ^world} <- rows,
              {l, h, _} <- get_in(spots.sockets, [id, :places, cell]) || [],
              y >= l and y <= h,
              do: id

        assert other == [],
               "socket #{socket}: #{inspect(target)} is itself a listed place of #{inspect(other)}"
      end
    end
  end

  test "a listed place may lie #{@overhang} m outside its district, on every side, and no farther" do
    # Cells of 2 m; the district is x 0..100, z 0..200.
    area = {0, 0, 100, 200}

    for cell <- [{-9, 50}, {58, 50}, {25, -9}, {25, 108}],
        do: assert(near_district?(cell, 2, area), inspect(cell))

    for cell <- [{-10, 50}, {59, 50}, {25, -10}, {25, 109}],
        do: refute(near_district?(cell, 2, area), inspect(cell))
  end

  test "a unit in the way: moved, gone, or the row is refused" do
    at = [3700.0, -842.0, -1650.0]

    defs =
      for {id, p} <- [{1, at}, {1, [3700.2, -842.0, -1650.0]}, {2, at}],
          do: %{creature_id: id, position: p, rotation: [1.0, 0.0, 0.0]}

    row = fn unit ->
      parse([Map.put(@good, "units", [Map.merge(%{"creature_id" => 1, "at" => at}, unit)])])
    end

    {%{"winterfest" => %{51 => moved}}, []} = row.(%{"to" => [3701, -842, -1651]})

    assert [%{position: [3701, -842, -1651], rotation: [1.0, 0.0, 0.0]} | rest] =
             Plugs.place(defs, moved)

    assert rest == tl(defs)

    {%{"winterfest" => %{51 => gone}}, []} = row.(%{"gone" => true})
    assert Plugs.place(defs, gone) == tl(defs)
    assert Plugs.place(defs, []) == defs

    for bad <- [
          %{},
          %{"gone" => false},
          %{"gone" => true, "to" => at},
          %{"to" => [1, 2]},
          %{"at" => nil, "gone" => true}
        ] do
      assert {rows, [error]} = row.(bad), "#{inspect(bad)} passes"
      assert rows == %{}
      assert error =~ "unit"
    end
  end

  test "a row that misses a value, or has one out of range, is refused: no default stands in" do
    assert {%{"winterfest" => %{51 => [%{flags: 63, socket_id: 1976}]}}, []} = parse([@good])

    for key <- ["world_id", "socket_id", "plug_id", "flags", "area"] do
      assert {rows, [error]} = parse([Map.delete(@good, key)]), "a row without #{key} passes"
      assert rows == %{}
      assert error =~ "#{key} is nil"
    end

    for {key, value} <- [{"flags", 0}, {"flags", 64}, {"flags", "63"}, {"socket_id", 0x4000}],
        do: assert({_, [_]} = parse([Map.put(@good, key, value)]))

    assert {_, [twice]} = parse([@good, Map.put(@good, "plug_id", 3114)])
    assert twice =~ "socket 1976 is there twice"
  end

  test "the flags of a row are the flags on the wire, whatever they are" do
    for flags <- [63, 62, 16, 1] do
      {%{"winterfest" => %{51 => rows}}, []} = parse([Map.put(@good, "flags", flags)])

      assert [{:up, _guid, {1976, 3245, ^flags}}] = LivePlugWire.plugs(Plugs.change([], rows))
    end
  end

  test "the packet is a housing plug's, field for field, but for the four numbers it is about" do
    {%{"winterfest" => %{51 => [row]}}, []} = parse([@good])
    [{:server_entity_create, payload}] = Plugs.change([], [row])

    # The entity BezgelorWorld.Zone.HousingHooks puts a plot's plug up with.
    housing = %ServerEntityCreate{
      guid: Plugs.guid(1976),
      entity_type: ServerEntityCreate.plug_type(),
      socket_id: 1976,
      plug_id: 3245,
      plug_flags: 63,
      faction1: 0,
      faction2: 0
    }

    {:ok, writer} = ServerEntityCreate.write(housing, PacketWriter.new())
    assert payload == PacketWriter.to_binary(writer)
  end

  @tag :client_oracle
  test "the client's parser takes the create and the destroy whole" do
    {%{"winterfest" => %{51 => [row]}}, []} = parse([@good])

    for {opcode, payload} <- Plugs.change([], [row]) ++ Plugs.change([row], []) do
      assert :ok = ClientOracle.accepts?(opcode, payload)
      cut = binary_part(payload, 0, byte_size(payload) - 1)
      assert {:error, _} = ClientOracle.accepts?(opcode, cut)
    end
  end

  # Is the cell's nearest edge within `@overhang` of the district?
  defp near_district?({ix, iz}, size, {x0, z0, x1, z1}) do
    (ix + 1) * size >= x0 - @overhang and ix * size <= x1 + @overhang and
      (iz + 1) * size >= z0 - @overhang and iz * size <= z1 + @overhang
  end
end
