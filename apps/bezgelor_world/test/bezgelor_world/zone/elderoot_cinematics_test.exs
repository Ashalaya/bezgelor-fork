defmodule BezgelorWorld.Zone.ElderootCinematicsTest do
  @moduledoc """
  Elderoot's story (Everstar Grove): using the Espernetic Interface for "Waking Elderoot" (6302)
  plays GC036, Elderoot Awakens; listening to Elderoot for "Everything You Ever Wanted to Know"
  (8784) plays GC037, Elderoot Burns (`BezgelorWorld.Scripts.ElderootCinematics`). Before, both
  steps were done with no cinematic at all.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.{ElderootAwakens, ElderootBurns}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.ElderootCinematics

  @interface 28_080
  @interface_at {-395.308, -885.6796, -3258.905}
  @elderoot 36_247
  @tree_at {-338.654, -909.635, -3263.055}
  @viewer %{guid: 0x2000_0042, position: {-392.0, -885.7, -3258.9}, faction: 166, race: 4}

  describe "in the zone" do
    setup do
      id = 72_950 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 990,
          instance_id: 853_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, ElderootCinematics, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    test "using the Espernetic Interface wakes Elderoot in GC036", %{id: id, zone: zone} do
      [interface] = creatures_of(zone, @interface, @interface_at, 20.0)

      guid =
        enter(zone, connection(),
          id: id,
          position: @viewer.position,
          character: [level: 4, faction_id: 166]
        )

      {:ok, _} = Instance.quest_command(zone, guid, {:add, 6302})
      refute_packet(:server_cinematic_notify, 300)

      Instance.activate_unit(zone, guid, interface.entity.guid)

      notify = await_packet(:server_cinematic_notify, 5_000)
      assert <<7::little-16, 2::little-16, 21_300::little-32, 36::little-16, _::binary>> = notify
      assert_action(zone, {:cinematic, ^guid, ElderootAwakens})
      assert state(id, 6302) == 2
    end

    test "listening to Elderoot plays GC037, once", %{id: id, zone: zone} do
      [elderoot] = creatures_of(zone, @elderoot, @tree_at, 120.0)

      guid =
        enter(zone, connection(),
          id: id,
          position: {-370.0, -909.0, -3262.0},
          character: [level: 4, faction_id: 166]
        )

      {:ok, _} = Instance.quest_command(zone, guid, {:add, 8784})
      Instance.entity_interact(zone, guid, elderoot.entity.guid)

      notify = await_packet(:server_cinematic_notify, 5_000)
      assert <<7::little-16, 2::little-16, 36_500::little-32, 37::little-16, _::binary>> = notify
      assert_action(zone, {:cinematic, ^guid, ElderootBurns})
      assert eventually(fn -> state(id, 8784) == 2 end, 3_000)

      # Completing the quest does not play it again.
      await_packet(:server_cinematic_complete)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, 8784})
      refute_packet(:server_cinematic_notify, 500)
    end
  end

  test "each camera of GC036 lasts as long as its Spline2" do
    assert shots(ElderootAwakens) == [{12_356, 0}, {12_358, 15_667}]
    assert_in_delta spline_ms(12_356), 15_667, 120
  end

  test "GC037 cuts on the boundaries of the rig's sequences, Spline2 12367 to 12373" do
    shots = shots(ElderootBurns)

    assert Enum.map(shots, &elem(&1, 0)) == [
             12_358,
             12_367,
             12_369,
             12_370,
             12_371,
             12_372,
             12_373
           ]

    # Each spline is over by the next cut (a camera holds its last frame until then), and the next
    # sequence starts within 0.4 s of its end, but where a shot is held on purpose (12367, 12372).
    for {{spline, at}, {_, next}} <- Enum.zip(shots, tl(shots)) do
      assert spline_ms(spline) <= next - at + 150, "Spline2 #{spline}"

      unless spline in [12_367, 12_372],
        do: assert(next - at - spline_ms(spline) <= 400, "Spline2 #{spline}")
    end
  end

  test "GC037 says Elderoot's five lines and the tree plays its sequence bound to the map's prop" do
    c = ElderootBurns.build(@viewer)
    assert Enum.map(Enum.take_every(c.texts, 2), &elem(&1, 1)) == Enum.to_list(578_492..578_496)
    assert [%{creature_id: 41_217}, %{creature_id: 51_063, prop: 1_616_496}] = c.actors

    {at, target} = ElderootBurns.sky_view()
    assert elem(target, 1) > elem(at, 1), "the sky shot looks up"
  end

  defp shots(module) do
    module.build(@viewer)
    |> Cinematic.packets(@viewer)
    |> Enum.flat_map(fn
      %World.ServerCinematicCameraSpline{spline_id: s, delay: d} -> [{s, d}]
      _ -> []
    end)
  end

  defp spline_ms(spline) do
    node = spline |> Store.get_spline_nodes() |> List.last()
    round(1000 * (node[:frameTime] || node[:frame_time]))
  end

  defp state(id, quest), do: (MemoryStore.dump(id) |> get_in([:quests, quest]) || %{})[:state]
end
