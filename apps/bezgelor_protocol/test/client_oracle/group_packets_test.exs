defmodule BezgelorProtocol.ClientOracle.GroupPacketsTest do
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerEntityGroupAssociation,
    ServerGroupActionResult,
    ServerGroupFlagsChanged,
    ServerGroupInviteReceived,
    ServerGroupInviteResult,
    ServerGroupJoin,
    ServerGroupLeave,
    ServerGroupLootRulesChange,
    ServerGroupMarkUnit,
    ServerGroupMaxSizeChange,
    ServerGroupMemberAdd,
    ServerGroupMemberFlagsChanged,
    ServerGroupMemberStatUpdate,
    ServerGroupPositionUpdate,
    ServerGroupPromote,
    ServerGroupReferral,
    ServerGroupRemove,
    ServerGroupRequestJoinResponse,
    ServerGroupRequestJoinResult,
    ServerGroupSendReadyCheck,
    ServerGroupUpdatePlayerRealm,
    ServerQuestShared,
    ServerZoneMapPing,
    ServerQuestShareResult
  }

  @tester %{
    name: "Tester",
    faction: 167,
    race: 1,
    class: 1,
    sex: 0,
    level: 3,
    path: 2,
    group_member_id: 1,
    health: 640,
    health_max: 700,
    realm_id: 1,
    world_zone_id: 647,
    world_id: 426
  }

  @other %{@tester | name: "Robot", level: 4, group_member_id: 2, health: 500}

  @members [
    %{identity: {1, 101}, flags: 0x2006, character: @tester, index: 1},
    %{identity: {1, 202}, flags: 0x2000, character: @other, index: 2}
  ]

  @group %{
    id: 7,
    flags: 1,
    members: @members,
    max_size: 5,
    loot_rule: 2,
    loot_rule_threshold: 2,
    loot_threshold: 3,
    harvest_rule: 1,
    leader: {1, 101},
    realm_id: 1,
    markers: [{1, 0x2000_0001}]
  }

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    opcode = module.opcode()
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
  end

  test "ServerGroupInviteResult",
    do:
      check(ServerGroupInviteResult, %ServerGroupInviteResult{
        group_id: 7,
        name: "Robot",
        result: 0
      })

  test "ServerGroupInviteReceived" do
    check(ServerGroupInviteReceived, %ServerGroupInviteReceived{
      group_id: 7,
      leader_index: 0,
      inviter_index: 0,
      members: [@tester]
    })
  end

  test "ServerGroupJoin",
    do: check(ServerGroupJoin, %ServerGroupJoin{target: {1, 202}, group: @group})

  test "ServerGroupJoin without markers",
    do:
      check(ServerGroupJoin, %ServerGroupJoin{
        target: {1, 101},
        group: %{@group | markers: [], members: tl(@members)}
      })

  test "ServerGroupMemberAdd",
    do:
      check(ServerGroupMemberAdd, %ServerGroupMemberAdd{group_id: 7, member: List.last(@members)})

  test "ServerGroupMemberStatUpdate",
    do:
      check(ServerGroupMemberStatUpdate, %ServerGroupMemberStatUpdate{
        group_id: 7,
        target: {1, 202},
        character: @other
      })

  test "ServerGroupPositionUpdate" do
    check(ServerGroupPositionUpdate, %ServerGroupPositionUpdate{
      group_id: 7,
      world_id: 426,
      updates: [
        %{identity: {1, 101}, position: {4150.8, -724.1, -5382.8}, world_zone_id: 647, flags: 0},
        %{identity: {1, 202}, position: {4151.0, -724.0, -5380.0}, world_zone_id: 647, flags: 2}
      ]
    })
  end

  test "ServerGroupLeave", do: check(ServerGroupLeave, %ServerGroupLeave{group_id: 7, reason: 3})

  test "ServerGroupRemove",
    do: check(ServerGroupRemove, %ServerGroupRemove{group_id: 7, target: {1, 202}, reason: 1})

  test "ServerGroupPromote",
    do:
      check(ServerGroupPromote, %ServerGroupPromote{
        group_id: 7,
        leader_index: 2,
        leader: {1, 202}
      })

  test "ServerGroupMemberFlagsChanged" do
    check(ServerGroupMemberFlagsChanged, %ServerGroupMemberFlagsChanged{
      group_id: 7,
      target: {1, 202},
      flags: 0x2006,
      from_promotion: true
    })
  end

  test "ServerGroupActionResult",
    do:
      check(ServerGroupActionResult, %ServerGroupActionResult{
        group_id: 7,
        target: {1, 101},
        result: 1
      })

  test "ServerGroupUpdatePlayerRealm" do
    check(ServerGroupUpdatePlayerRealm, %ServerGroupUpdatePlayerRealm{
      group_id: 7,
      target: {1, 202},
      world_zone_id: 647,
      world_id: 426
    })
  end

  test "ServerGroupLootRulesChange",
    do: check(ServerGroupLootRulesChange, %ServerGroupLootRulesChange{group_id: 7})

  test "ServerGroupFlagsChanged",
    do: check(ServerGroupFlagsChanged, %ServerGroupFlagsChanged{group_id: 7, flags: 3})

  test "ServerGroupMaxSizeChange",
    do:
      check(ServerGroupMaxSizeChange, %ServerGroupMaxSizeChange{
        group_id: 7,
        flags: 3,
        max_size: 20
      })

  test "ServerGroupSendReadyCheck",
    do:
      check(ServerGroupSendReadyCheck, %ServerGroupSendReadyCheck{
        group_id: 7,
        invoker: {1, 101},
        message: "Ready?"
      })

  test "ServerGroupMarkUnit",
    do:
      check(ServerGroupMarkUnit, %ServerGroupMarkUnit{
        group_id: 7,
        marker: 1,
        unit_id: 0x2000_0001
      })

  test "ServerEntityGroupAssociation",
    do:
      check(ServerEntityGroupAssociation, %ServerEntityGroupAssociation{unit_id: 101, group_id: 7})

  test "ServerQuestShared",
    do: check(ServerQuestShared, %ServerQuestShared{sharer_unit_id: 101, quest_id: 5486})

  test "ServerQuestShareResult",
    do:
      check(ServerQuestShareResult, %ServerQuestShareResult{
        quest_id: 5486,
        audience: 1,
        result: 26,
        unit_id: 101
      })

  test "ServerGroupReferral",
    do:
      check(ServerGroupReferral, %ServerGroupReferral{
        group_id: 7,
        invitee: {1, 303},
        name: "Third"
      })

  test "ServerGroupRequestJoinResponse" do
    member = %{identity: {1, 303}, flags: 0, character: %{@other | name: "Third"}, index: 0}

    check(ServerGroupRequestJoinResponse, %ServerGroupRequestJoinResponse{
      group_id: 7,
      member: member
    })
  end

  test "ServerGroupRequestJoinResult",
    do:
      check(ServerGroupRequestJoinResult, %ServerGroupRequestJoinResult{
        group_id: 7,
        name: "Robot",
        result: 2,
        is_join: true
      })

  test "ServerZoneMapPing",
    do:
      check(ServerZoneMapPing, %ServerZoneMapPing{
        pinger: {1, 101},
        position: {-3584.5, -850.0, -2100.25}
      })

  test "ClientZoneMapPing: the client's own packer, read back by ours" do
    # The client's 32-byte struct: identity (realm u32, padding, id u64), then x, y, z.
    struct =
      <<1::little-32, 0::32, 101::little-64, -3584.5::little-float-32, -850.0::little-float-32,
        -2100.25::little-float-32, 0::32>>

    assert {:ok, payload, 174} = ClientOracle.pack(:client_zone_map_ping, struct)

    assert {:ok, %{position: {-3584.5, -850.0, -2100.25}}} =
             BezgelorProtocol.Packets.World.ClientGroup.read(:client_zone_map_ping, payload)
  end
end
