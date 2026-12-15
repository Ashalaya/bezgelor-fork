defmodule Bezgelor.Events.BotStatsTest do
  use BezgelorDb.DataCase, async: false

  alias Bezgelor.Events.{BotStats, Event, Taxonomy}
  alias Bezgelor.Events.Sink.Postgres

  @to ~U[2026-12-14 12:30:00Z]

  defp write(name, attrs, at),
    do:
      :ok =
        Postgres.write_events([
          Event.to_row(Taxonomy.fetch(name), attrs, DateTime.to_unix(at, :microsecond))
        ])

  defp at(minutes_ago), do: DateTime.add(@to, -minutes_ago, :minute)

  test "counts each character's, in every hour, the empty ones too" do
    from = at(180)
    for m <- [5, 10, 100], do: write(:combat_kill, %{character_id: 1, creature_id: 7}, at(m))
    write(:combat_kill, %{character_id: 2, creature_id: 8}, at(20))
    write(:combat_death, %{character_id: 2}, at(20))
    write(:quest_completed, %{character_id: 1, quest_id: 5}, at(20))
    write(:session_logout, %{character_id: 1, reason: :logout, played_s: 600}, at(1))
    # Somebody else's, and before the time asked for
    write(:combat_kill, %{character_id: 3, creature_id: 9}, at(5))
    write(:combat_kill, %{character_id: 1, creature_id: 7}, at(181))

    s = BotStats.summary([1, 2], from, :hour, @to)
    assert %{kills: 3, deaths: 0, quests: 1, played_s: 600} = s.bots[1]
    assert %{kills: 1, deaths: 1, quests: 0, played_s: 0} = s.bots[2]
    assert s.hunted == [{7, 3}, {8, 1}]
    assert Enum.map(s.series, &{&1.at.hour, &1.kills}) == [{9, 0}, {10, 1}, {11, 0}, {12, 3}]
  end

  test "by the day, and for nobody" do
    write(:combat_kill, %{character_id: 1, creature_id: 7}, at(24 * 60))
    s = BotStats.summary([1], at(2 * 24 * 60), :day, @to)
    assert Enum.map(s.series, &{&1.at.day, &1.kills}) == [{12, 0}, {13, 1}, {14, 0}]
    assert %{bots: bots, hunted: [], series: [_ | _]} = BotStats.summary([], at(120), :hour, @to)
    assert bots == %{}
  end
end
