defmodule BezgelorProtocol.NodePoseTest do
  # Mining and relic nodes sit dug in: only the stone shows, the crab under it stays in the
  # ground (BezgelorData.BurrowedNodes).
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  @guid 0x4000_0010
  @stand_state 12

  defp harvest_node(creature_id, entity_type \\ 5) do
    position = {3606.116, -844.536, -2145.469}

    %{
      entity: %BezgelorCore.Entity{
        guid: @guid,
        type: :creature,
        level: 10,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        health: 1540,
        max_health: 1540,
        creature_id: creature_id,
        faction: 219
      },
      template: %{display_info: 27_356, max_health: 1540, level: 10, faction: :neutral},
      ai: BezgelorCore.AI.new(position, wander_enabled: false),
      spawn_def: %{
        entity_type: entity_type,
        creature_id: creature_id,
        display_info: 27_356,
        faction1: 219,
        faction2: 219,
        stat_overrides: [%{stat_id: 0, value: 1540.0}, %{stat_id: 10, value: 10.0}]
      }
    }
  end

  defp stand_state(state) do
    state
    |> ServerEntityCreate.from_creature()
    |> Map.fetch!(:stats)
    |> List.keyfind(@stand_state, 0)
  end

  defp pose_packets(state) do
    for {:server_entity_stand_state, data} <- CreatureView.packets_for(state) do
      r = PacketReader.new(data)
      {:ok, unit, r} = PacketReader.read_uint32(r)
      {:ok, stand_state, r} = PacketReader.read_bits(r, 4)
      {:ok, emote, _r} = PacketReader.read_bits(r, 14)
      {unit, stand_state, emote}
    end
  end

  test "an Iron Node is created dug in: StandState 7, then Emotes 80 (Default_Cast_Burrow_Loop)" do
    iron = harvest_node(18_563)
    assert stand_state(iron) == {@stand_state, 2, 7}
    assert pose_packets(iron) == [{@guid, 7, 80}]
  end

  test "ore and relic nodes of every tier sit dug in, also the underground Iron Node" do
    # Titanium, Platinum, Xenocite, Galactium, Standard Relic Node, Kinetic Relic Node
    for id <- [24_518, 20_408, 24_681, 32_041, 32_043, 26_369, 31_816] do
      assert pose_packets(harvest_node(id)) == [{@guid, 7, 80}], "creature #{id}"
    end
  end

  test "an Active Relic Node, an Ore Wurm and a plant keep their own pose" do
    # (their models have no Default_Cast_Burrow_Loop)
    for id <- [26_456, 22_763, 23_294] do
      assert stand_state(harvest_node(id)) == nil, "creature #{id}"
      assert pose_packets(harvest_node(id)) == [], "creature #{id}"
    end
  end

  test "only a harvest unit: the same creature as another entity type is left alone" do
    assert stand_state(harvest_node(18_563, 0)) == nil
    assert pose_packets(harvest_node(18_563, 0)) == []
  end

  test "a node killed in view is not sent the pose" do
    iron = harvest_node(18_563)
    dead = %{iron | ai: %{iron.ai | state: :dead}}
    assert pose_packets(dead) == []
  end

  describe "stone stages (BezgelorData.BurrowedNodes.stage_display/3)" do
    alias BezgelorData.BurrowedNodes

    test "an Iron Node hit as measured on retail: smaller after 968, 1767 and 2360 damage" do
      # Retail: it stood after 2,360 damage and went at 2,754, so it had 2,360 to 2,754 health.
      for max <- [2_400, 2_500, 2_600] do
        stage = &BurrowedNodes.stage_display(18_563, max - &1, max)
        assert stage.(780) == nil, "#{max}"
        assert stage.(968) == 27_357, "#{max}"
        assert stage.(1_378) == 27_357, "#{max}"
        assert stage.(1_767) == 27_358, "#{max}"
        assert stage.(2_360) == 27_359, "#{max}"
      end
    end

    test "a smaller Iron Node (Disguise 2) has one stage left: after 831 of about 1,000 health" do
      stage = &BurrowedNodes.stage_display(18_565, 1_000 - &1, 1_000)
      assert stage.(421) == nil
      assert stage.(831) == 27_359
    end

    test "a relic node drops its pieces, a node without stages stays as it is" do
      assert BurrowedNodes.stages(26_369) == [{1, 25_968}, {2, 25_969}, {3, 25_970}]
      # MiningHorde.m3 has one display; Disguise 3 is already the smallest stone.
      assert BurrowedNodes.stages(18_566) == []
      assert BurrowedNodes.stage_display(18_566, 1, 100) == nil
      assert BurrowedNodes.next_display(18_563) == 27_357
    end
  end
end
