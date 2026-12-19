defmodule BezgelorProtocol.Packets.World.PublicEventEndTest do
  @moduledoc """
  ServerPublicEventEnd (0x00D6), the message a public event sends each member when it
  ends: the scoreboard summary. Its layout is the client's unpack function
  `Msg_00d6_ServerPublicEventEnd_unpack` (0x14007bb80, message table row 0x00d6,
  struct 104 bytes):

    * `PublicEventId 14, Reason u32, ElapsedTimeMs u32`;
    * personal stats (`FUN_14007b930`, the 0x0139 message): `Mask u32`,
      `count 5 bits` and `count` u32 values, in the mask's bit order;
    * team stats: `count u32`, then each (`FUN_14007b9e0`, the 0x0137 message):
      `TeamId 14` and stats;
    * participants: `count u32`, then each (`FUN_14007ba50`, struct 48 bytes):
      `TeamId 14, UnitId u32, RealmId 14, CharacterId u64, Class u32, Path u32`
      and stats;
    * objective statuses: `count u32`, then each `ObjectiveId 15, Status u32`;
    * `RewardTier u32, RewardType u32`, then the three reward thresholds read as
      0xC bytes (`FUN_140337160`: three u32).

  The client rejects a message that does not end where its unpack function stops, so a
  field of the wrong width, or one left out, drops the player: with a dungeon's last boss
  the event's end is the first message of the kill (`stormtalon_kill_packets_test.exs`).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{PublicEventData, ServerPublicEventEnd}

  defp packet do
    %ServerPublicEventEnd{
      event_id: 145,
      reason: 1,
      elapsed_ms: 1_234_567,
      personal_stats: %{damage: 1_234, kills: 5, deaths: 0, healed: 10, medal_points: 100},
      team_stats: [
        %{team: 1, stats: %{damage: 5_000, kills: 20, deaths: 1}},
        %{team: 2, stats: %{damage: 4_000, kills: 17, deaths: 2}}
      ],
      participants: [
        %{
          team: 1,
          unit_id: 536_870_935,
          realm_id: 1,
          character_id: 77_001,
          class: 2,
          path: 2,
          stats: %{damage: 1_234, kills: 5}
        },
        %{
          team: 1,
          unit_id: 536_870_936,
          realm_id: 1,
          character_id: 77_002,
          class: 4,
          path: 0,
          stats: %{damage: 900, healed: 10}
        }
      ],
      objective_statuses: [
        {312, :succeeded},
        {313, :succeeded},
        {314, :succeeded},
        {842, :succeeded}
      ],
      reward_tier: 3,
      reward_type: 1,
      reward_thresholds: [1_500, 6_000, 7_600]
    }
  end

  defp encode(packet) do
    # Exactly what the zone does (`Zone.ScriptHooks.encode/1`, `Zone.PublicEvents`):
    # no flush before `to_binary/1`, which pads the last byte.
    {:ok, writer} = ServerPublicEventEnd.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp read_bits(reader, count) do
    {:ok, value, rest} = PacketReader.read_bits(reader, count)
    {value, rest}
  end

  defp read_stats(reader) do
    {mask, reader} = read_bits(reader, 32)
    {count, reader} = read_bits(reader, 5)
    {values, reader} = read_items(reader, count, &read_bits(&1, 32))
    {{mask, values}, reader}
  end

  # A u32 count and the entries that follow it, as the client reads them.
  defp read_list(reader, fun) do
    {count, reader} = read_bits(reader, 32)
    read_items(reader, count, fun)
  end

  defp read_items(reader, 0, _fun), do: {[], reader}

  defp read_items(reader, count, fun) do
    {item, reader} = fun.(reader)
    {items, reader} = read_items(reader, count - 1, fun)
    {[item | items], reader}
  end

  # Bits of the payload the reader has not consumed (the last byte's padding, 0 to 7).
  defp unread_bits(%PacketReader{data: data, byte_pos: pos, bit_pos: bits}),
    do: (byte_size(data) - pos) * 8 - bits

  test "the layout is the client's: ids and times, stats, teams, participants, objectives, rewards" do
    payload = encode(packet())
    reader = PacketReader.new(payload)

    {event_id, reader} = read_bits(reader, 14)
    {reason, reader} = read_bits(reader, 32)
    {elapsed_ms, reader} = read_bits(reader, 32)
    assert {event_id, reason, elapsed_ms} == {145, 1, 1_234_567}

    # Personal stats: the mask names the stats present, in PublicEventStats bit order
    # (damage 0, kills 3, deaths 4, healed 5, medal_points 13), then a 5-bit count and
    # the values in that order.
    {personal, reader} = read_stats(reader)
    assert personal == {0b10_0000_0011_1001, [1_234, 5, 0, 10, 100]}

    {teams, reader} =
      read_list(reader, fn reader ->
        {team, reader} = read_bits(reader, 14)
        {stats, reader} = read_stats(reader)
        {{team, stats}, reader}
      end)

    # (damage 0, kills 3, deaths 4: mask bits 0, 3 and 4)
    assert teams == [
             {1, {0b1_1001, [5_000, 20, 1]}},
             {2, {0b1_1001, [4_000, 17, 2]}}
           ]

    {participants, reader} =
      read_list(reader, fn reader ->
        {team, reader} = read_bits(reader, 14)
        {unit_id, reader} = read_bits(reader, 32)
        {realm_id, reader} = read_bits(reader, 14)
        {character_id, reader} = read_bits(reader, 64)
        {class, reader} = read_bits(reader, 32)
        {path, reader} = read_bits(reader, 32)
        {stats, reader} = read_stats(reader)
        {{team, unit_id, realm_id, character_id, class, path, stats}, reader}
      end)

    assert participants == [
             {1, 536_870_935, 1, 77_001, 2, 2, {0b1001, [1_234, 5]}},
             {1, 536_870_936, 1, 77_002, 4, 0, {0b10_0001, [900, 10]}}
           ]

    {statuses, reader} =
      read_list(reader, fn reader ->
        {id, reader} = read_bits(reader, 15)
        {status, reader} = read_bits(reader, 32)
        {{id, status}, reader}
      end)

    assert statuses == [{312, 2}, {313, 2}, {314, 2}, {842, 2}]

    {reward_tier, reader} = read_bits(reader, 32)
    {reward_type, reader} = read_bits(reader, 32)
    assert {reward_tier, reward_type} == {3, 1}

    # The three thresholds are 0xC bytes with no count (`FUN_140337160`).
    {thresholds, reader} =
      Enum.reduce(1..3, {[], reader}, fn _, {values, reader} ->
        {value, reader} = read_bits(reader, 32)
        {[value | values], reader}
      end)

    assert Enum.reverse(thresholds) == [1_500, 6_000, 7_600]

    # Nothing after the thresholds but the last byte's padding (0 to 7 bits): the client
    # reads the thresholds as 0xC bytes and reads no further (`FUN_140337160`), and
    # `accepts?/2` refuses a payload with whole bits it did not read.
    assert unread_bits(reader) in 0..7
  end

  test "a packet of nothing but defaults is the empty summary, and still ends after the thresholds" do
    payload = encode(%ServerPublicEventEnd{})
    reader = PacketReader.new(payload)

    {event_id, reader} = read_bits(reader, 14)
    {reason, reader} = read_bits(reader, 32)
    {elapsed_ms, reader} = read_bits(reader, 32)
    assert {event_id, reason, elapsed_ms} == {0, 1, 0}

    {personal, reader} = read_stats(reader)
    assert personal == {0, []}
    assert {[], reader} = read_list(reader, &read_stats/1)
    assert {[], reader} = read_list(reader, &read_stats/1)
    assert {[], reader} = read_list(reader, &read_list(&1, fn reader -> {nil, reader} end))
    # Three thresholds, no count in front of them.
    assert {[0, 0, 0], _reader} = read_items(reader, 3, &read_bits(&1, 32))
  end

  test "an objective status is PublicEventStatus: 0 inactive, 1 active, 2 succeeded, 3 failed" do
    assert Enum.map([:inactive, :active, :succeeded, :failed], &PublicEventData.status/1) == [
             0,
             1,
             2,
             3
           ]

    assert PublicEventData.status(3) == 3
  end
end
