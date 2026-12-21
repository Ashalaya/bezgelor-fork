defmodule BezgelorWorld.Quest.HolidayDailiesDrawTest do
  @moduledoc """
  The Winterfest dailies are offered as the client draws them: a giver shows the quests its
  PeriodicQuestGroup draws from the DailyRandomSeed the server sent at login (`BezgelorCore.PeriodicDraw`).
  Whatever the client shows, the server must accept, on every day of the event and for both sides.

  What this checks: the server's offers are the draw of the same module (`BezgelorCore.PeriodicDraw`) on the
  groups of the designed file, with the seed of the day. It does not check the client: the client's draw
  is pinned by the seed 0 values (`BezgelorCore.PeriodicDraw` tests, and `holiday_dailies_seed0_test.exs` on
  the fallback) and by the byte-level login test. The draw of a day other than seed 0 against the client
  itself is unverified; no client capture exists for it.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.PeriodicDraw
  alias BezgelorData.DataDir
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, QuestLog}

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    LiveEvents.override("winterfest", :on)

    on_exit(fn ->
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)

    :ok
  end

  # The sets as the data file states them: %{faction, groups: [%{group, offer, quests}]}.
  defp sets do
    {:ok, body} = File.read(DataDir.resolve("designed_holiday_dailies.json"))
    {:ok, %{"dailies" => rows}} = Jason.decode(body)

    for row <- rows do
      %{
        faction: row["faction"],
        groups:
          for group <- row["groups"] do
            %{
              group: group["group"],
              offer: group["offer"],
              quests: group["quests"],
              weights: Map.new(Enum.zip(group["quests"], group["weights"]))
            }
          end
      }
    end
  end

  # The client's draw of a set on a day whose number is `seed`, sorted.
  defp client_draw(set, seed) do
    set.groups
    |> Enum.flat_map(fn group ->
      quests = group.quests |> Enum.sort() |> Enum.map(&{&1, Map.fetch!(group.weights, &1)})
      PeriodicDraw.draw(group.group, group.offer, quests, seed)
    end)
    |> Enum.sort()
  end

  # 20 to 31 December 2026 (the event's days), noon UTC: inside the quest day.
  defp event_days,
    do: for(d <- 20..31, do: DateTime.new!(Date.new!(2026, 12, d), ~T[12:00:00], "Etc/UTC"))

  defp log_for(now), do: %{QuestLog.new() | seed: QuestLog.daily_seed(now)}

  test "every day of 20 to 31 December, each side: the server offers what the client's draw shows" do
    for set <- sets(), now <- event_days() do
      seed = QuestLog.daily_seed(now)
      client = client_draw(set, seed)
      server = HolidayDailies.offers(set.faction, now, log_for(now))

      assert server == client,
             "faction #{set.faction} on #{DateTime.to_date(now)}: the client draws #{inspect(client)}, " <>
               "the server offers #{inspect(server)}"

      for quest_id <- client do
        assert HolidayDailies.available?(quest_id, set.faction, now, log_for(now)),
               "#{quest_id} is on the client's list on #{DateTime.to_date(now)} but refused"
      end
    end
  end

  test "three dailies a side every day, and over 20 December to 2 January every daily comes up" do
    days =
      for d <- 0..13,
          do: DateTime.add(DateTime.new!(~D[2026-12-20], ~T[12:00:00], "Etc/UTC"), d * 86_400)

    for set <- sets() do
      offers = for now <- days, do: HolidayDailies.offers(set.faction, now, log_for(now))

      assert Enum.all?(offers, &(length(&1) == 3)),
             "faction #{set.faction}: #{inspect(Enum.map(offers, &length/1))} a day"

      all = set.groups |> Enum.flat_map(& &1.quests) |> Enum.sort()

      assert Enum.sort(Enum.uniq(List.flatten(offers))) == all,
             "faction #{set.faction}: not every daily came up in 20 Dec to 2 Jan"
    end
  end
end
