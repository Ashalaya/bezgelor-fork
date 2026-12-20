defmodule BezgelorWorld.Quest.HolidayDailiesWireTest do
  @moduledoc """
  The daily seed on the wire. A player logs in on 22 December 2026 and the server writes ServerQuestInit
  (ServerQuestList) into bytes; the seed is read back from those bytes, not from the struct, and the zone
  that loads the log on 23 December must offer and accept the three the login's seed draws, for both sides.

  The expected seed is the day's number of `QuestLog.daily_seed/1` for 22 December 2026, computed outside
  the server: `erlang:phash2(calendar:date_to_gregorian_days(2026, 12, 22), 16#1_0000_0000)`. The sets are
  the PeriodicDraw of that seed (groups 88 to 91), worked out by hand from the same algorithm outside the
  repository and checked there against the six seed 0 contracts. Both sides differ from the seed 0 sets, so a
  login that sends 0 fails for both factions.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.WallClock
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerQuestList
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @dominion 166
  @exile 167
  @login_seed 935_716_249
  @exile_three [10_035, 10_432, 10_448]
  @dominion_three [10_034, 10_416, 10_418]
  @dominion_character 4_472_001
  @exile_character 4_472_002

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    LiveEvents.override("winterfest", :on)

    on_exit(fn ->
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
      WallClock.reset!()
    end)

    :ok
  end

  defp clock_at!(date) do
    target = DateTime.new!(date, ~T[12:00:00], "Etc/UTC")
    WallClock.put_offset!(DateTime.diff(target, DateTime.utc_now(), :millisecond))
  end

  # The player stands with the quest's own giver in view, as the client's ClientQuestAccept needs.
  defp ctx(faction, now, quest_id) do
    %{
      visible_creatures: MapSet.new(Relations.givers(quest_id)),
      level: 50,
      race: 1,
      class: 1,
      faction: faction,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: now
    }
  end

  # The bytes of ServerQuestInit for the log, read back field by field: the three counts (no quests
  # here, so each is 0 and nothing is bit-packed) and the trailing uint64 daily seed.
  defp wire_seed(log, now) do
    {:ok, writer} = ServerQuestList.write(QuestLog.init_packet(log, now), PacketWriter.new())
    bytes = PacketWriter.to_binary(writer)

    reader = PacketReader.new(bytes)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, seed, _reader} = PacketReader.read_uint64(reader)
    seed
  end

  defp login_and_zone(faction, character_id, expected) do
    MemoryStore.reset(character_id)

    # Login on 22 December: the server's number for the day goes out in ServerQuestInit.
    clock_at!(~D[2026-12-22])
    login_seed = QuestLog.daily_seed()
    login_log = PlayerQuests.load(%{id: character_id, daily_seed: login_seed})
    sent = wire_seed(login_log, WallClock.now())

    assert sent == @login_seed,
           "ServerQuestInit carries #{sent} on 22 December, the day's seed is #{@login_seed}"

    # The zone loads the log on 23 December, from the seed the login sent (read off the bytes).
    clock_at!(~D[2026-12-23])
    now = WallClock.now()
    zone_log = PlayerQuests.load(%{id: character_id, daily_seed: sent})

    offered = HolidayDailies.offers(faction, now, zone_log)
    assert offered == Enum.sort(expected), "offered #{inspect(offered)} on 23 December"

    Enum.reduce(offered, zone_log, fn quest_id, log ->
      assert {:ok, log, _events} = QuestLog.accept(log, quest_id, ctx(faction, now, quest_id)),
             "#{quest_id} is offered to a player who logged in on 22 December and is refused"

      log
    end)

    MemoryStore.reset(character_id)
  end

  test "a Dominion player: the seed on the wire is the day's, and the three it draws are taken" do
    login_and_zone(@dominion, @dominion_character, @dominion_three)
  end

  test "an Exile player: the seed on the wire is the day's, and the three it draws are taken" do
    login_and_zone(@exile, @exile_character, @exile_three)
  end
end
