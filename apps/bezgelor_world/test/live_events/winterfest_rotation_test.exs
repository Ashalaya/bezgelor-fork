defmodule BezgelorWorld.LiveEvents.WinterfestRotationTest do
  @moduledoc """
  The Winterfest dailies' rotation (docs/design/live-events.md): the client's PeriodicQuestSet 71
  (the Exile quests) and 72 (the Dominion ones) offer three of the holiday dailies (Quest2 category
  69) a day, the same three for every player of the faction, another three the next day, and none of
  them while Winterfest is off.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.LiveEvents

  alias BezgelorWorld.Quest.{
    ClientActivation,
    HolidayDailies,
    LiveEventGivers,
    QuestLog,
    Relations
  }

  @dominion 166
  @exile 167
  # The dailies of the sets: Quest2 periodicQuestGroupId 88 to 91, category 69 (Holiday).
  @dominion_rotation [9759, 10_034, 10_414, 10_416, 10_418, 10_447]
  @exile_rotation [9758, 10_035, 10_415, 10_417, 10_432, 10_448]
  # Not part of the rotation: "To the Lofty Outlet" (9829, 9830) and "Commercial Caroling" (10459, 10460).
  @outside [9829, 9830, 10_459, 10_460]

  @day ~U[2026-12-20 12:00:00Z]

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})

    on_exit(fn ->
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)

    :ok
  end

  defp log(completed \\ []) do
    QuestLog.new(
      for quest_id <- completed do
        %{id: quest_id, state: 3, flags: 0, objectives: [], reset: ~U[2026-12-21 10:00:00Z]}
      end
    )
  end

  test "a fixed day offers each faction's three dailies, the same for two players" do
    for {faction, rotation} <- [{@dominion, @dominion_rotation}, {@exile, @exile_rotation}] do
      one = HolidayDailies.offers(faction, @day, log())
      two = HolidayDailies.offers(faction, @day, log([10_459]))

      assert one == two, "the day's offer depends on the player, not only on the day"
      assert length(one) == 3, "faction #{faction} is offered #{inspect(one)}"
      assert Enum.uniq(one) == one
      assert Enum.sort(one) == one

      for quest_id <- one do
        assert quest_id in rotation, "#{quest_id} is not a daily of the sets"
      end
    end
  end

  test "the next day offers another selection, and over the rotation every daily comes up" do
    for {faction, rotation} <- [{@dominion, @dominion_rotation}, {@exile, @exile_rotation}] do
      days = for offset <- 0..9, do: DateTime.add(@day, offset * 86_400)

      offers = for day <- days, do: HolidayDailies.offers(faction, day, log())

      assert Enum.all?(offers, &(length(&1) == 3))

      assert hd(offers) != Enum.at(offers, 1),
             "faction #{faction}: the same three two days running"

      assert Enum.sort(Enum.uniq(List.flatten(offers))) == Enum.sort(rotation)
    end
  end

  test "the day turns over at the dailies' 10:00 UTC reset, not at midnight" do
    assert HolidayDailies.day(~U[2026-12-20 09:59:59Z]) == ~D[2026-12-19]
    assert HolidayDailies.day(~U[2026-12-20 10:00:00Z]) == ~D[2026-12-20]

    assert HolidayDailies.offers(@dominion, ~U[2026-12-20 09:59:59Z], log()) ==
             HolidayDailies.offers(@dominion, ~U[2026-12-19 12:00:00Z], log())
  end

  test "a daily already completed today is not offered again that day" do
    [first | _] = today = HolidayDailies.offers(@dominion, @day, log())
    assert length(today) == 3

    assert HolidayDailies.offers(@dominion, @day, log([first])) == today -- [first]
    refute HolidayDailies.available?(first, @dominion, @day, log([first]))

    # Completed, it comes back once its daily reset has passed, on the next day the rotation
    # draws it (the group of two turns by one a day, so within two days).
    later =
      Enum.find_value(1..4, fn offset ->
        at = DateTime.add(@day, offset * 86_400)

        if first in HolidayDailies.offers(@dominion, at, log()),
          do: at,
          else: nil
      end)

    assert later, "#{first} never comes up again"
    assert first in HolidayDailies.offers(@dominion, later, log([first]))
  end

  test "a daily of the set that today's selection leaves out is not offered" do
    today = HolidayDailies.offers(@dominion, @day, log())
    left_out = @dominion_rotation -- today
    assert length(left_out) == 3

    for quest_id <- today, do: assert(HolidayDailies.available?(quest_id, @dominion, @day, log()))

    for quest_id <- left_out,
        do: refute(HolidayDailies.available?(quest_id, @dominion, @day, log()))

    # The other side's dailies are not this faction's offer, and the other way round.
    for quest_id <- @exile_rotation -- today,
        do: refute(HolidayDailies.available?(quest_id, @dominion, @day, log()))

    for quest_id <- @exile_rotation -- HolidayDailies.offers(@exile, @day, log()),
        do: refute(HolidayDailies.available?(quest_id, @exile, @day, log()))
  end

  test "quests outside the sets are none of the rotation's business" do
    for quest_id <- @outside do
      assert HolidayDailies.available?(quest_id, @dominion, @day, log())
    end
  end

  test "with Winterfest off, nothing of the sets is offered" do
    LiveEvents.override("winterfest", :off)

    for {faction, rotation} <- [{@dominion, @dominion_rotation}, {@exile, @exile_rotation}] do
      assert HolidayDailies.offers(faction, @day, log()) == []

      for quest_id <- rotation do
        refute HolidayDailies.available?(quest_id, faction, @day, log()),
               "#{quest_id} is offered with Winterfest off"
      end
    end

    assert HolidayDailies.available?(10_459, @dominion, @day, log())
  end

  describe "the quest giver's dialog" do
    test "offers the day's dailies and none of the sets' others, and none at all while Winterfest is off" do
      now = DateTime.utc_now()

      for {faction, rotation} <- [{@dominion, @dominion_rotation}, {@exile, @exile_rotation}] do
        today = HolidayDailies.offers(faction, now, log())

        for quest_id <- rotation do
          dialogs =
            for giver <- Relations.givers(quest_id), do: ClientActivation.dialog(giver, %{})

          offered = Enum.any?(dialogs, &({:new, quest_id} in &1))

          assert offered == quest_id in today,
                 "#{quest_id} offered at its giver: #{offered}, drawn today: #{quest_id in today}"
        end
      end

      # Papa Phineas' "To the Lofty Outlet" is no set's daily: it is offered through the SuperMall's
      # event (supermall, off in 1.2.7), so the dialog offers it only once that event is on.
      refute {:new, 9829} in ClientActivation.dialog(68_648, %{})
      LiveEvents.override("supermall", :on)
      assert ClientActivation.dialog(68_648, %{}) == [{:new, 9829}]
      LiveEvents.override("supermall", :auto)

      LiveEvents.override("winterfest", :off)

      for quest_id <- @dominion_rotation ++ @exile_rotation,
          giver <- Relations.givers(quest_id) do
        refute {:new, quest_id} in ClientActivation.dialog(giver, %{}),
               "#{quest_id} is offered with Winterfest off"
      end
    end
  end

  describe "taking a daily the rotation does not offer today" do
    defp ctx(faction) do
      %{
        visible_creatures: MapSet.new(),
        level: 50,
        race: 1,
        class: 1,
        faction: faction,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: @day
      }
    end

    test "is refused, and today's three are taken" do
      [taken | _] = today = HolidayDailies.offers(@dominion, @day, log())
      left_out = @dominion_rotation -- today

      assert {:ok, log, _events} = QuestLog.accept(QuestLog.new(), taken, ctx(@dominion))

      for quest_id <- left_out do
        assert {:error, :not_offered_today} =
                 QuestLog.accept(QuestLog.new(), quest_id, ctx(@dominion)),
               "#{quest_id} was taken though the day does not offer it"
      end

      # The Exile dailies are not the Dominion player's to take, nor the other way round.
      assert {:error, :not_offered_today} =
               QuestLog.accept(QuestLog.new(), hd(@exile_rotation), ctx(@dominion))

      assert {:error, _} = QuestLog.accept(log, taken, ctx(@dominion))
    end

    test "is refused with Winterfest off" do
      LiveEvents.override("winterfest", :off)

      # Refused either way: as the event's own refusal where the daily's giver is a unit of the
      # event (`LiveEventGivers`), which is checked first, and as not offered today otherwise.
      for quest_id <- @dominion_rotation do
        expected =
          if LiveEventGivers.event_of(quest_id), do: :event_closed, else: :not_offered_today

        assert {:error, ^expected} = QuestLog.accept(QuestLog.new(), quest_id, ctx(@dominion)),
               "#{quest_id}: refused for the wrong reason with Winterfest off"
      end

      # A daily outside the sets is not the rotation's to refuse: Commercial Caroling's giver is a
      # unit of the event, so it is refused as the event's own, and never as not offered today.
      assert LiveEventGivers.event_of(10_459) == "winterfest"

      assert {:error, :event_closed} = QuestLog.accept(QuestLog.new(), 10_459, ctx(@dominion))

      # With the event on, it is taken as before.
      LiveEvents.override("winterfest", :on)
      assert {:ok, _, _} = QuestLog.accept(QuestLog.new(), 10_459, ctx(@dominion))
    end
  end
end
