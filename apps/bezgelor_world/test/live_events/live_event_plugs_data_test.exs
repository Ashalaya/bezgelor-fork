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
  alias BezgelorWorld.LiveEvents.Plugs
  alias BezgelorWorld.LivePlugWire

  # The capital and the map its plugs are cut from.
  @maps %{51 => "Map\\Eastern51Plugs", 22 => "Map\\Western22Plugs"}

  @good %{
    "world_id" => 51,
    "socket_id" => 1976,
    "plug_id" => 3245,
    "flags" => 63,
    "area" => [3520, -1760, 3776, -1568],
    "provenance" => "derived",
    "basis" => "a test"
  }

  defp file do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/designed_live_event_plugs.json")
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
end
