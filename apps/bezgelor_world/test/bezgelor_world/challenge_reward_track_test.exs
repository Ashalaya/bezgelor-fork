defmodule BezgelorWorld.ChallengeRewardTrackTest do
  @moduledoc """
  The client's challenge log cannot show a challenge that names no reward track. Selecting one in the
  log (ChallengeLog.lua `OnListItemClick`) stores `clgClicked:GetRewardTrack()` as the log's reward
  track, and `UpdateRewardTracker` then calls `GetAllRewards` on it (ChallengeLog.lua line 542).

  In the client, `Challenge:GetRewardTrack` (WildStar64.exe 0x1406858d0) reads the challenge's
  `rewardTrackId` (copied from the Challenge table, record offset 0x54, to the challenge's +0x14 at
  0x14048cc74) and calls the RewardTrack push helper (0x1406b9790). That helper pushes nothing when the
  id is not a known track (0 is never one), yet the binding still returns one value, so Lua gets the
  challenge itself back. A Challenge has no `GetAllRewards`: "attempt to call method 'GetAllRewards'
  (a nil value)" on every redraw, and the log's reward tracker (where challenge rewards are claimed)
  stays broken until another zone is picked.

  Imbuement: Eager Egg Hunt (1026, Celestion) and Boulder Got Back (1029, Algoroc) are such
  challenges. An area does not unlock a challenge without a reward track; a game master can still
  unlock one by id.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge

  @eager_egg_hunt 1026
  @boulder_got_back 1029
  # Celestion, the area 1026 is restricted to; The Crystal Shards (Western Algoroc), 1029's.
  @celestion 248
  @crystal_shards 365

  defp track_known?(id), do: id > 0 and match?({:ok, _}, Store.get(:reward_tracks, id))

  test "the two reported challenges name no reward track" do
    assert Challenge.info(@eager_egg_hunt).reward_track == 0
    assert Challenge.info(@boulder_got_back).reward_track == 0
  end

  test "entering Celestion or The Crystal Shards does not unlock them" do
    {s, out} = Challenge.zones_entered(%Challenge{}, [@celestion, @crystal_shards], 1_000)

    for id <- [@eager_egg_hunt, @boulder_got_back] do
      refute match?(%{unlocked: true}, s.records[id])
      refute Enum.any?(out, &match?({:save, ^id, _}, &1))
    end
  end

  test "every challenge an area unlocks names a reward track the client has, and the others still unlock" do
    all = Challenge.area_index() |> Map.values() |> List.flatten()
    assert 253 in all
    assert Enum.reject(all, &track_known?(Challenge.info(&1).reward_track)) == []
  end

  test "a game master can still unlock one by id" do
    {s, out} = Challenge.unlock(%Challenge{}, @eager_egg_hunt, 1_000)
    assert match?(%{unlocked: true}, s.records[@eager_egg_hunt])
    assert out != []
  end
end
