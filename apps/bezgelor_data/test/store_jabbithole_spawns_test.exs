defmodule BezgelorData.StoreJabbitholeSpawnsTest do
  @moduledoc """
  Farside (world 1421) has no NexusForever capture. Its spawns come from the Jabbithole archive's
  sightings (`creature_spawns_jabbithole.json`, derived, written by
  `tools/spawn_importer/jabbithole_spawns.py`) and the store adds them to the captured worlds.
  """
  use ExUnit.Case

  alias BezgelorData.Store

  @farside 1421

  test "Farside's creatures and objects are in the store" do
    assert {:ok, zone} = Store.get_creature_spawns(@farside)
    assert zone.zone_name == "Farside"
    assert zone.creature_spawns != []
    assert zone.object_spawns != []
  end

  test "a captured world is still the captured one" do
    # Whitevale (51) is in creature_spawns.json; the Jabbithole file holds no world of its own.
    assert {:ok, zone} = Store.get_creature_spawns(51)
    assert length(zone.creature_spawns) > 1_000
  end

  test "the file names its provenance" do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/creature_spawns_jabbithole.json")
    doc = path |> File.read!() |> Jason.decode!()
    assert doc["provenance"] == "derived"
    assert doc["basis"] =~ "Jabbithole"
    assert Enum.map(doc["zone_spawns"], & &1["world_id"]) == [@farside]
  end
end
