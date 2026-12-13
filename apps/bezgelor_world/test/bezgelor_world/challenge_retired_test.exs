defmodule BezgelorWorld.ChallengeRetiredTest do
  @moduledoc """
  66 rows of the Challenge table have no name and no progress text in the client's text table (their
  text ids are set, the strings are gone): retired or development rows in WorldZones 262 and 1480 and a
  few others. They were unlocked when a player entered their area and started, so a player saw an
  unnamed challenge with no goal text counting down and failing: 349 starts of challenge 996 in
  production, none finished (reports: failed-challenge banner that never leaves, an unnamed cooldown).
  A challenge with neither text is not unlocked by an area any more (a GM can still unlock it by id);
  `config :bezgelor_world, challenge_skip_retired: false` restores the old reading.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Names
  alias BezgelorData.Store
  alias BezgelorWorld.Challenge

  @retired 996
  # 996 is restricted to WorldZone 37; a named challenge of the same zone is Radish Pull's neighbour in the log.
  @its_zone 37

  defp retired_ids do
    for c <- Store.list(:challenges),
        Names.text(c.localizedTextIdName) in [nil, ""],
        Names.text(c.localizedTextIdProgress) in [nil, ""],
        do: c.id
  end

  test "the rows without any text are the retired ones" do
    ids = retired_ids()
    assert @retired in ids
    assert length(ids) > 30
    refute 253 in ids
    assert Challenge.retired?(@retired)
    refute Challenge.retired?(253)
  end

  test "walking into the area of a retired challenge does not unlock it" do
    {s, out} = Challenge.zones_entered(%Challenge{}, [@its_zone], 1_000)
    refute match?(%{unlocked: true}, s.records[@retired])

    refute Enum.any?(out, fn
             {:save, @retired, _} -> true
             _ -> false
           end)
  end

  test "no area unlocks any retired challenge, and the named ones still unlock" do
    all = Challenge.area_index() |> Map.values() |> List.flatten()
    assert all -- retired_ids() != []
    assert Enum.filter(retired_ids(), &(&1 in all)) == []
    assert 253 in all
  end

  test "a game master can still unlock one by id" do
    {s, out} = Challenge.unlock(%Challenge{}, @retired, 1_000)
    assert match?(%{unlocked: true}, s.records[@retired])
    assert out != []
  end

  test "the switch restores the old reading" do
    Application.put_env(:bezgelor_world, :challenge_skip_retired, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_skip_retired) end)
    refute Challenge.retired?(@retired)
  end
end
