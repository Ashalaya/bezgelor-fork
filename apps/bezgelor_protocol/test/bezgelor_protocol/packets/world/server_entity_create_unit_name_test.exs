defmodule BezgelorProtocol.Packets.World.ServerEntityCreateUnitNameTest do
  @moduledoc """
  A creature that a TargetGroup of type 9 lists carries its id in the entity-create packet's
  third unknown structure (type 1, the 18-bit value), because the client matches such a group
  against that value (unit+0x140) and not against the creature id: without it the client never
  offers the talk of a TalkToTargetGroup objective such as "Rescue Trapped Aurin" (quest 6671,
  group 3665 = Frazzle 30923). See `BezgelorData.UnitNameGroups`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.UnitNameGroups
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.PacketWriter

  @frazzle 30_923
  @frizz 30_924
  # A creature no TargetGroup of type 9 lists (the test unit of Creature2 id 1).
  @unlisted 1

  defp state(creature_id) do
    %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0001,
        type: :creature,
        level: 7,
        position: {1177.8, -933.2, -3078.6},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: creature_id,
        faction: 363
      },
      template: %{display_info: 28_125, max_health: 100, level: 7},
      spawn_def: %{entity_type: 0, faction1: 363, faction2: 363}
    }
  end

  defp bits(packet) do
    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    byte_size(writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()) * 8
  end

  test "the type 9 groups list the Aurin of A Fiery Escape and not an unrelated creature" do
    assert UnitNameGroups.member?(@frazzle)
    assert UnitNameGroups.member?(@frizz)
    refute UnitNameGroups.member?(@unlisted)
  end

  test "a creature a type 9 group lists sends its id, one that none lists does not" do
    assert %{unit_name_id: @frazzle} = ServerEntityCreate.from_creature(state(@frazzle))
    assert %{unit_name_id: 0} = ServerEntityCreate.from_creature(state(@unlisted))
  end

  test "the members of a group whose units are stated instead send none (GitHub 1021)" do
    # Blackfrost Security and Blackfrost Analyst, listed by the groups of Toxin Feeders (5347) and
    # Neurotoxin Samples (5348): with their id in the packet the client marks them for those quests.
    for id <- [22_680, 22_681] do
      refute UnitNameGroups.member?(id)
      assert %{unit_name_id: 0} = ServerEntityCreate.from_creature(state(id))
    end
  end

  test "the structure is type 1: 2 + 32 + 18 bits instead of type 0's 2 + 1" do
    plain = ServerEntityCreate.from_creature(state(@unlisted))
    named = ServerEntityCreate.from_creature(state(@frazzle))

    assert named.unit_name_id == @frazzle
    # 49 more bits, whatever the padding of the last byte.
    assert bits(named) - bits(plain) in [48, 56]
  end
end
