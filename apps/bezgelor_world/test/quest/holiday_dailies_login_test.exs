defmodule BezgelorWorld.Quest.HolidayDailiesLoginTest do
  @moduledoc """
  A player who logs in gets a DailyRandomSeed in ServerQuestInit (`QuestLog.init_packet/2`), and her client
  draws the day's rotating dailies from it. The client keeps that number until the next login, so a zone
  that loads her log later, on a later day, must still offer and accept the three the login showed.
  The clock is moved before the login and again after it, as a real session runs.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.WallClock
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @dominion 166
  @exile 167
  @dominion_character 4_471_001
  @exile_character 4_471_002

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

  # The clock at `date` noon UTC, moved from the real one (a test build only; WallClock.put_offset!/1).
  defp clock_at!(date) do
    target = DateTime.new!(date, ~T[12:00:00], "Etc/UTC")
    WallClock.put_offset!(DateTime.diff(target, DateTime.utc_now(), :millisecond))
  end

  defp ctx(faction, now) do
    %{
      visible_creatures: MapSet.new(),
      level: 50,
      race: 1,
      class: 1,
      faction: faction,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: now
    }
  end

  defp run_login_scenario(faction, character_id) do
    MemoryStore.reset(character_id)

    # Login on 20 December: the number the client gets and keeps.
    clock_at!(~D[2026-12-20])
    login_seed = QuestLog.daily_seed()
    login_now = WallClock.now()
    login_log = PlayerQuests.load(%{id: character_id, daily_seed: login_seed})

    login_packet = QuestLog.init_packet(login_log, login_now)
    assert login_packet.daily_random_seed == login_seed

    offered = HolidayDailies.offers(faction, login_now, login_log)
    assert length(offered) == 3, "the login shows #{inspect(offered)}"

    # Later, on 23 December, the zone loads her log again: the login's number still draws the dailies.
    clock_at!(~D[2026-12-23])
    zone_now = WallClock.now()
    zone_log = PlayerQuests.load(%{id: character_id, daily_seed: login_seed})

    assert HolidayDailies.offers(faction, zone_now, zone_log) == offered,
           "the day changed under a player who logged in on 20 December"

    # Each of the three is taken at its giver; the log is kept as the zone keeps it.
    Enum.reduce(offered, zone_log, fn quest_id, log ->
      assert {:ok, log, _events} = QuestLog.accept(log, quest_id, ctx(faction, zone_now)),
             "#{quest_id} is shown at the giver and refused"

      log
    end)

    WallClock.reset!()
    MemoryStore.reset(character_id)
    offered
  end

  test "a Dominion player who logged in on 20 December takes the three the login showed" do
    assert [_, _, _] = run_login_scenario(@dominion, @dominion_character)
  end

  test "an Exile player who logged in on 20 December takes the three the login showed" do
    assert [_, _, _] = run_login_scenario(@exile, @exile_character)
  end
end
