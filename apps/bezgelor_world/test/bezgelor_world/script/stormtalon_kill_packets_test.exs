defmodule BezgelorWorld.Script.StormtalonKillPacketsTest do
  @moduledoc """
  GitHub #2408: in Stormtalon's Lair killing Stormtalon (Creature2 17163) sent the player
  back to the login screen. The client does that when it cannot read a message or when its
  connection process dies, so this test kills him with a player whose connection records
  every message the zone sends, from the kill to two seconds after, and checks each one: it
  encodes, the client's own parser reads all of it and nothing more, the player's session is
  still alive and the zone's scripts raised nothing.

  The player is a level 27 Engineer (class 2) with a real character row, as in the report
  (world 382): the event's end, the reward rotation bonus and the boss's loot all need the
  character and its account, and they are the messages that follow the kill.

  `ServerPublicEventEnd` is the first message of the kill and the only one that had no test
  at all: it is decoded here as the client reads it and written again with
  `ServerPublicEventEnd.write/2`, which must reproduce the captured bytes exactly.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase,
    only: [checkout_sandbox: 1, create_account: 0, create_character!: 2]

  import Bitwise

  alias BezgelorProtocol.{ClientOracle, Opcode, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{PublicEventData, ServerEntityCreate, ServerPublicEventEnd}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.StormtalonsLair

  @moduletag :database
  @moduletag timeout: 120_000

  # The player's character and its account are rows (the event's end, its reward and the
  # rotation bonus read them), so the test owns a database connection.
  setup :checkout_sandbox

  @world 382
  @aethros 17_166
  @stormtalon 17_163
  @exit_portal 40_770
  @bound [
    17_160,
    33_405,
    17_166,
    32_703,
    17_163,
    33_406,
    24_474,
    34_711,
    33_361,
    33_362,
    17_173,
    34_702,
    36_598,
    67_379,
    17_316,
    34_707,
    31_592,
    34_712,
    36_707
  ]

  # How long after the kill the zone's messages are collected (the loot, the event's
  # rewards and the rotation bonus all follow it within this).
  @tail_ms 2_000

  defp start_lair do
    creature_bindings =
      for id <- @bound, {m, a} <- Registry.lookup(:creature, id), do: {:creature, [id], m, a}

    map = {:map, [@world], StormtalonsLair, %{miniboss: :breeze_binder}}

    start_zone(
      world_id: @world,
      instance_id: 900_000 + System.unique_integer([:positive]),
      instance: %{kind: :dungeon, difficulty: 0, owner: {:solo, 1}},
      scripts: [map | creature_bindings]
    )
  end

  defp alive(zone, id, position \\ {0.0, 0.0, 150.0}) do
    zone |> creatures_of(id, position, 2_000.0) |> Enum.filter(&(&1.ai.state != :dead))
  end

  defp kill(zone, guid, player) do
    c = Instance.get_creature(zone, guid)
    damage(zone, guid, player, c.entity.health + 10)
  end

  # -- reading back the messages --------------------------------------------------------

  # Every message the connection got since the last call, oldest first. Each one was
  # already checked against the client's parser by `ScriptCase.connection/0`; the verdict
  # is not kept, so the messages are checked again here, explicitly.
  defp sent(acc \\ []) do
    receive do
      {:sent, opcode, payload, _verdict} -> sent([{opcode, payload} | acc])
      {:connection_message, _message} -> sent(acc)
    after
      300 -> Enum.reverse(acc)
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp read_bits(reader, count) do
    {:ok, value, reader} = PacketReader.read_bits(reader, count)
    {value, reader}
  end

  defp read_items(reader, 0, _fun), do: {[], reader}

  defp read_items(reader, count, fun) do
    {item, reader} = fun.(reader)
    {items, reader} = read_items(reader, count - 1, fun)
    {[item | items], reader}
  end

  # The client's reading of the stats structure (`FUN_14007b930`): mask, a 5-bit count and
  # the values in the mask's bit order.
  defp read_stats(reader) do
    {mask, reader} = read_bits(reader, 32)
    {count, reader} = read_bits(reader, 5)
    {values, reader} = read_items(reader, count, &read_bits(&1, 32))
    {{mask, values}, reader}
  end

  # ServerPublicEventEnd as `Msg_00d6_ServerPublicEventEnd_unpack` (0x14007bb80) reads it.
  defp decode_end(payload) do
    reader = PacketReader.new(payload)
    {event_id, reader} = read_bits(reader, 14)
    {reason, reader} = read_bits(reader, 32)
    {elapsed_ms, reader} = read_bits(reader, 32)
    {personal, reader} = read_stats(reader)

    {team_stats, reader} =
      read_list(reader, fn reader ->
        {team, reader} = read_bits(reader, 14)
        {stats, reader} = read_stats(reader)
        {%{team: team, stats: stats}, reader}
      end)

    {participants, reader} =
      read_list(reader, fn reader ->
        {team, reader} = read_bits(reader, 14)
        {unit_id, reader} = read_bits(reader, 32)
        {realm_id, reader} = read_bits(reader, 14)
        {character_id, reader} = read_bits(reader, 64)
        {class, reader} = read_bits(reader, 32)
        {path, reader} = read_bits(reader, 32)
        {stats, reader} = read_stats(reader)

        {%{
           team: team,
           unit_id: unit_id,
           realm_id: realm_id,
           character_id: character_id,
           class: class,
           path: path,
           stats: stats
         }, reader}
      end)

    {statuses, reader} =
      read_list(reader, fn reader ->
        {id, reader} = read_bits(reader, 15)
        {status, reader} = read_bits(reader, 32)
        {{id, status}, reader}
      end)

    {reward_tier, reader} = read_bits(reader, 32)
    {reward_type, reader} = read_bits(reader, 32)
    {thresholds, reader} = read_items(reader, 3, &read_bits(&1, 32))

    %{
      event_id: event_id,
      reason: reason,
      elapsed_ms: elapsed_ms,
      personal_stats: stats_map(personal),
      team_stats: Enum.map(team_stats, &%{&1 | stats: stats_map(&1.stats)}),
      participants: Enum.map(participants, &%{&1 | stats: stats_map(&1.stats)}),
      objective_statuses: statuses,
      reward_tier: reward_tier,
      reward_type: reward_type,
      reward_thresholds: thresholds,
      unread_bits: (byte_size(payload) - reader.byte_pos) * 8 - reader.bit_pos
    }
  end

  # A u32 count and the entries after it (`FUN_14006c090(.., 0x20)` then the loop).
  defp read_list(reader, fun) do
    {count, reader} = read_bits(reader, 32)
    read_items(reader, count, fun)
  end

  # The mask's bits name the stats present, in `PublicEventStats` order
  # (PublicEventData.stat_names/0 is the same list).
  defp stats_map({mask, values}) do
    names = PublicEventData.stat_names()

    names
    |> Enum.with_index()
    |> Enum.filter(fn {_name, bit} -> (mask &&& 1 <<< bit) != 0 end)
    |> Enum.map(fn {name, _bit} -> name end)
    |> Enum.zip(values)
    |> Map.new()
  end

  # -- the test --------------------------------------------------------------------------

  test "killing Stormtalon sends the player only messages the client reads whole" do
    zone = start_lair()
    arena = StormtalonsLair.arena()
    {x, y, z} = arena

    account = create_account()
    character = create_character!(account.id, %{class: 2, level: 27, race: 1, faction_id: 167})
    conn = connection()

    player =
      enter(
        zone,
        conn,
        id: character.id,
        position: {x - 40.0, y, z},
        login: true,
        character: [level: 27, class: 2, account_id: account.id]
      )

    # The event joins the instance's players; its members are who gets the end.
    assert eventually(fn -> match?(%{members: 1}, public_events(zone)[145]) end, 5_000)

    # Aethros dies, and the player walks into the arena volume that summons Stormtalon.
    [aethros | _] =
      eventually(
        fn ->
          case alive(zone, @aethros) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        3_000
      )

    {:ok, :killed, _} = kill(zone, aethros.entity.guid, player)
    Instance.player_moved(zone, player, {x + 5.0, y, z}, {0.0, 0.0, 0.0})

    [stormtalon | _] =
      eventually(
        fn ->
          case alive(zone, @stormtalon, arena) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        5_000
      )

    assert eventually(fn -> alive(zone, @exit_portal, {81.83, -10.61, 305.7}) == [] end, 1_000)

    # The kill: every message from here to @tail_ms after it is checked.
    _ = sent()
    {:ok, :killed, _} = kill(zone, stormtalon.entity.guid, player)
    packets = collect_packets_for(@tail_ms)

    # The player's session and the zone survive the kill.
    assert Process.alive?(conn), "the player's connection process died on the kill"
    assert Process.alive?(zone_pid(zone)), "the zone process died on the kill"
    assert script_errors(zone) == []

    opcodes = packets |> Enum.map(&elem(&1, 0)) |> Enum.frequencies()

    assert opcodes[:server_public_event_end] == 1,
           "no event end in the kill's messages: #{inspect(opcodes)}"

    assert Map.get(opcodes, :server_entity_create, 0) > 0, "no unit was created for the player"

    for {opcode, payload} <- packets do
      # A message the client has a reader for, with a body, and one it reads whole: every
      # bit but the last byte's padding.
      assert {:ok, _id} = Opcode.fetch(opcode), "#{opcode} is not a message of the client's table"

      assert byte_size(payload) > 0 or opcode in [:server_entity_destroy],
             "#{opcode} with no body"

      if ClientOracle.available?() do
        assert :ok = ClientOracle.accepts?(opcode, payload),
               "#{opcode} (#{byte_size(payload)} bytes) is not read whole by the client: #{inspect(ClientOracle.unpack(opcode, payload))}"
      end
    end
  end

  test "the event's end the kill sends is the client's layout, read back and written again" do
    zone = start_lair()
    arena = StormtalonsLair.arena()
    {x, y, z} = arena

    conn = connection()

    player =
      enter(
        zone,
        conn,
        id: 7_801,
        position: {x - 40.0, y, z},
        login: false,
        character: [level: 27, class: 2]
      )

    assert eventually(fn -> match?(%{members: 1}, public_events(zone)[145]) end, 5_000)

    [aethros | _] =
      eventually(
        fn ->
          case alive(zone, @aethros) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        3_000
      )

    {:ok, :killed, _} = kill(zone, aethros.entity.guid, player)
    Instance.player_moved(zone, player, {x + 5.0, y, z}, {0.0, 0.0, 0.0})

    [stormtalon | _] =
      eventually(
        fn ->
          case alive(zone, @stormtalon, arena) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        5_000
      )

    _ = sent()
    {:ok, :killed, _} = kill(zone, stormtalon.entity.guid, player)

    [{:server_public_event_end, payload}] =
      for {:server_public_event_end, _} = packet <- collect_packets_for(@tail_ms), do: packet

    # As much of the event as the client is told: its id, the reason (1 is success), how
    # long it ran, the objectives, and the thresholds the medal was read from.
    end_packet = decode_end(payload)
    assert end_packet.event_id == 145
    assert end_packet.reason == 1
    assert end_packet.elapsed_ms > 0
    assert end_packet.reward_thresholds == [1_500, 6_000, 7_600]
    # (the kill's own boss and the one before him: 313 Aethros and 314 Stormtalon succeeded;
    # 3201 is the 40-minute timer bonus, 842 the deathless challenge)
    assert {313, 2} in end_packet.objective_statuses
    assert {314, 2} in end_packet.objective_statuses
    assert {3201, 2} in end_packet.objective_statuses
    assert {842, 2} in end_packet.objective_statuses
    # The client reads the three thresholds and stops: 0 to 7 bits of padding are left.
    assert end_packet.unread_bits in 0..7

    # One member: the player, in the event's only team, with their own stats.
    assert [%{team: 1, character_id: character_id, unit_id: unit_id, stats: stats}] =
             end_packet.participants

    assert character_id == 7_801
    assert unit_id == BezgelorCore.EntityId.player(7_801)
    assert is_integer(stats[:damage]) and stats[:damage] > 0
    assert [%{team: 1}] = end_packet.team_stats
    assert end_packet.personal_stats == stats

    # Writing it again says exactly the same thing, which is what the client was sent.
    rewritten =
      encode(%ServerPublicEventEnd{
        event_id: end_packet.event_id,
        reason: end_packet.reason,
        elapsed_ms: end_packet.elapsed_ms,
        personal_stats: end_packet.personal_stats,
        team_stats: end_packet.team_stats,
        participants: end_packet.participants,
        objective_statuses: end_packet.objective_statuses,
        reward_tier: end_packet.reward_tier,
        reward_type: end_packet.reward_type,
        reward_thresholds: end_packet.reward_thresholds
      })

    assert rewritten == payload, "the event end does not round-trip through its writer"

    if ClientOracle.available?() do
      assert :ok = ClientOracle.accepts?(ServerPublicEventEnd.opcode(), rewritten)
    end
  end

  # The exit portal the kill spawns (Creature2 40770, an InstancePortal) is the only dungeon
  # exit portal spawned with a facing (`yaw: 54 deg` in `StormtalonsLair.finish/1`); the
  # others pass none. Its ServerEntityCreate carries that rotation, and it is what the client
  # draws where the player leaves.
  test "the exit portal the kill spawns encodes as an instance portal, facing the way the script sent it" do
    zone = start_lair()
    arena = StormtalonsLair.arena()
    {x, y, z} = arena

    player =
      enter(zone, connection(),
        id: 7_802,
        position: {x - 40.0, y, z},
        login: false,
        character: [level: 27, class: 2]
      )

    assert eventually(fn -> match?(%{members: 1}, public_events(zone)[145]) end, 5_000)

    [aethros | _] =
      eventually(
        fn ->
          case alive(zone, @aethros) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        3_000
      )

    {:ok, :killed, _} = kill(zone, aethros.entity.guid, player)
    Instance.player_moved(zone, player, {x + 5.0, y, z}, {0.0, 0.0, 0.0})

    [stormtalon | _] =
      eventually(
        fn ->
          case alive(zone, @stormtalon, arena) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        5_000
      )

    {:ok, :killed, _} = kill(zone, stormtalon.entity.guid, player)

    [portal] =
      eventually(
        fn ->
          case alive(zone, @exit_portal, {81.83, -10.61, 305.7}) do
            [_ | _] = list -> list
            _ -> nil
          end
        end,
        3_000
      )

    # What the zone sent for it: its own struct, written the way the zone writes it.
    packet = ServerEntityCreate.from_creature(portal)
    assert packet.entity_type == ServerEntityCreate.instance_portal_type()
    assert packet.creature_id == @exit_portal

    payload = encode(packet)
    assert byte_size(payload) > 0

    if ClientOracle.available?() do
      assert :ok = ClientOracle.accepts?(ServerEntityCreate.opcode(), payload)
    end

    # The facing the script passed (`yaw: 54 deg`), not the default of 0: yaw is the
    # rotation's first component, and the other two are level.
    assert {yaw, pitch, roll} = packet.rotation
    assert_in_delta yaw, 54.0 * :math.pi() / 180, 0.0001
    assert {pitch, roll} == {0.0, 0.0}
  end

  defp zone_pid({world_id, instance_id}) do
    Enum.find_value(BezgelorWorld.Zone.InstanceSupervisor.list_instances(), fn
      {^world_id, ^instance_id, pid} -> pid
      _other -> nil
    end)
  end
end
