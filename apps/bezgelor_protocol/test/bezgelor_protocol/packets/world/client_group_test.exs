defmodule BezgelorProtocol.Packets.World.ClientGroupTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ClientGroup

  defp bytes(fun), do: PacketWriter.new() |> fun.() |> PacketWriter.to_binary()

  defp identity(w, id), do: w |> PacketWriter.write_bits(1, 14) |> PacketWriter.write_uint64(id)

  test "ClientGroupInvite" do
    payload =
      bytes(
        &(&1
          |> PacketWriter.write_wide_string("Robot")
          |> PacketWriter.write_wide_string(""))
      )

    assert {:ok, %{name: "Robot", realm_name: ""}} =
             ClientGroup.read(:client_group_invite, payload)
  end

  test "ClientGroupInviteResponse" do
    payload =
      bytes(
        &(&1
          |> PacketWriter.write_uint64(7)
          |> PacketWriter.write_bits(1, 1)
          |> PacketWriter.write_uint32(0))
      )

    assert {:ok, %{group_id: 7, accept: true}} =
             ClientGroup.read(:client_group_invite_response, payload)
  end

  test "ClientGroupLeave, Kick, Promote, SetRole" do
    assert {:ok, %{group_id: 7, disband: true}} =
             ClientGroup.read(
               :client_group_leave,
               bytes(&(&1 |> PacketWriter.write_uint64(7) |> PacketWriter.write_bits(1, 1)))
             )

    kick = bytes(&(&1 |> PacketWriter.write_uint64(7) |> identity(42)))
    assert {:ok, %{group_id: 7, target: 42}} = ClientGroup.read(:client_group_kick, kick)
    assert {:ok, %{group_id: 7, target: 42}} = ClientGroup.read(:client_group_promote, kick)

    role =
      bytes(
        &(&1
          |> PacketWriter.write_uint64(7)
          |> identity(42)
          |> PacketWriter.write_uint32(0x2000)
          |> PacketWriter.write_uint32(0x20))
      )

    assert {:ok, %{target: 42, current_flags: 0x2000, changed_flag: 0x20}} =
             ClientGroup.read(:client_group_set_role, role)
  end

  test "ClientGroupLootRulesChange, MarkUnit, QuestShare" do
    rules =
      bytes(fn w ->
        w
        |> PacketWriter.write_uint64(7)
        |> PacketWriter.write_bits(1, 3)
        |> PacketWriter.write_bits(2, 3)
        |> PacketWriter.write_bits(4, 4)
        |> PacketWriter.write_bits(0, 2)
      end)

    assert {:ok, %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 4, harvest_rule: 0}} =
             ClientGroup.read(:client_group_loot_rules_change, rules)

    mark = bytes(&(&1 |> PacketWriter.write_uint32(3) |> PacketWriter.write_uint32(0x2000_0001)))

    assert {:ok, %{marker: 3, unit_id: 0x2000_0001}} =
             ClientGroup.read(:client_group_mark_unit, mark)

    assert {:ok, %{quest_id: 3480}} =
             ClientGroup.read(:client_quest_share, bytes(&PacketWriter.write_bits(&1, 3480, 15)))

    result = bytes(&(&1 |> PacketWriter.write_bits(3480, 15) |> PacketWriter.write_bits(1, 1)))

    assert {:ok, %{quest_id: 3480, accept: true}} =
             ClientGroup.read(:client_quest_share_result, result)
  end

  test "ClientZoneMapPing: the sender's identity, then the position" do
    ping =
      bytes(fn w ->
        w
        |> identity(42)
        |> PacketWriter.write_float32(-3584.5)
        |> PacketWriter.write_float32(-850.0)
        |> PacketWriter.write_float32(-2_100.25)
      end)

    assert {:ok, %{position: {-3584.5, -850.0, -2100.25}}} =
             ClientGroup.read(:client_zone_map_ping, ping)

    # A NaN coordinate is refused, as is a short message.
    nan =
      bytes(fn w ->
        w
        |> identity(42)
        |> PacketWriter.write_bits(0x7FC0_0000, 32)
        |> PacketWriter.write_float32(0.0)
        |> PacketWriter.write_float32(0.0)
      end)

    assert {:error, _} = ClientGroup.read(:client_zone_map_ping, nan)
    assert {:error, _} = ClientGroup.read(:client_zone_map_ping, bytes(&identity(&1, 42)))
  end
  test "ClientGroupMentor, CancelMentoring, CloseMentoringDialog (142 and 64 bits)" do
    payload = bytes(&(&1 |> PacketWriter.write_uint64(7) |> identity(42)))
    assert bit_size(payload) == 144

    assert {:ok, %{group_id: 7, target: 42}} = ClientGroup.read(:client_group_mentor, payload)

    assert {:ok, %{group_id: 7, target: 42}} =
             ClientGroup.read(:client_group_close_mentoring_dialog, payload)

    assert {:ok, %{group_id: 7}} =
             ClientGroup.read(:client_group_cancel_mentoring, bytes(&PacketWriter.write_uint64(&1, 7)))
  end

  test "ServerGroupMentor: group, member index, mentor, mentee, cancel bit (239 bits)" do
    alias BezgelorProtocol.Packets.World.ServerGroupMentor

    {:ok, w} =
      ServerGroupMentor.write(
        %ServerGroupMentor{group_id: 7, member_index: 1, mentor: {1, 5}, mentee: {1, 6}, cancel: true},
        PacketWriter.new()
      )

    data = PacketWriter.to_binary(w)
    assert byte_size(data) == div(64 + 32 + 78 + 78 + 1 + 7, 8)
    <<7::little-64, 1::little-32, _::binary>> = data
  end
end
