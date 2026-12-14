defmodule BezgelorData.StoreJabbitholeSpawnsTest do
  @moduledoc """
  Farside (world 1421), the Northern Wastes (1658), Star-Comm Basin (2979) and the Crimson Badlands (2997) have
  no NexusForever capture. Their spawns come
  from the Jabbithole archive's sightings (`creature_spawns_jabbithole.json`, derived, written by
  `tools/spawn_importer/jabbithole_spawns.py`) and the store adds them to the captured worlds.
  """
  use ExUnit.Case

  alias BezgelorData.Store

  @farside 1421
  @star_comm_basin 2979
  @northern_wastes 1658
  @crimson_badlands 2997

  for {world, name} <- [
        {@farside, "Farside"},
        {@northern_wastes, "Northern Wastes"},
        {@star_comm_basin, "Star-Comm Basin"},
        {@crimson_badlands, "Crimson Badlands"}
      ] do
    test "#{name}'s creatures and objects are in the store" do
      assert {:ok, zone} = Store.get_creature_spawns(unquote(world))
      assert zone.zone_name == unquote(name)
      assert zone.creature_spawns != []
      assert zone.object_spawns != []
    end
  end

  test "Star-Comm Basin's daily givers stand there" do
    # Station Optimization (9396) is given by Creature2 59763 and Secure Star-Comm Basin (9378) by 58369
    # (questIdGiven); both were seen in the basin.
    {:ok, zone} = Store.get_creature_spawns(@star_comm_basin)
    placed = MapSet.new(zone.creature_spawns, & &1.creature_id)
    assert 59_763 in placed
    assert 58_369 in placed
  end

  test "the Northern Wastes' and the Crimson Badlands' quest givers stand there" do
    # Varynn Longstar 33952 gives They'll Thank You Later (7076); Zami Tel 35872 gives Slash And Burn (7456).
    for {world, giver} <- [{@northern_wastes, 33_952}, {@crimson_badlands, 35_872}] do
      {:ok, zone} = Store.get_creature_spawns(world)
      assert giver in MapSet.new(zone.creature_spawns, & &1.creature_id)
    end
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
    worlds = [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands]
    assert Enum.map(doc["zone_spawns"], & &1["world_id"]) == worlds
    assert Enum.all?(doc["skipped"], &(Map.get(&1, "world_id", @farside) in worlds))
  end
end
