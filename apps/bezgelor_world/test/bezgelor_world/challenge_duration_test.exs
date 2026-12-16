defmodule BezgelorWorld.ChallengeDurationTest do
  @moduledoc """
  A challenge's time limit is its own, not one for all: the client tables have no column for it (the retail server
  sent it, ServerChallengeUpdate TimeTotalActive), so `designed_challenge_durations.json` lists the challenges whose
  time a retail source shows. Record Time (315) runs 4 minutes in a retail recording (FlamingGnats, 2018-10-19):
  the server gave it 5, as every challenge.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerChallengeUpdate
  alias BezgelorWorld.Challenge

  @record_time 315
  # Everything's Coming Up Radishes: no retail time known.
  @radishes 521

  defp started(id, now) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    Challenge.activate(s, id, now, %{force: true})
  end

  defp updates(out),
    do: for({:send, %ServerChallengeUpdate{challenges: cs}} <- out, c <- cs, do: c)

  test "Record Time runs the 4 minutes of the retail recording" do
    assert Challenge.duration_ms(@record_time) == 240_000

    {s, out} = started(@record_time, 1_000)

    assert %{duration: 240_000, deadline: 241_000} = s.active[@record_time]
    assert [%{time_total_active: 240_000, time_activated_dt: 240_000}] = updates(out)
  end

  test "a challenge with no retail time keeps 5 minutes" do
    assert Challenge.duration_ms(@radishes) == 300_000

    {s, _out} = started(@radishes, 1_000)
    assert s.active[@radishes].duration == 300_000
  end

  test "times vary by challenge: Pilfering Pearls 3 minutes, Pinchers of Peril 9" do
    assert Challenge.duration_ms(328) == 180_000
    assert Challenge.duration_ms(426) == 540_000
  end

  test "every listed time is a positive whole number of ms with its source" do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_challenge_durations.json")
    %{"challenges" => rows} = path |> File.read!() |> Jason.decode!()

    for row <- rows do
      assert is_integer(row["id"]) and is_integer(row["duration_ms"]) and row["duration_ms"] > 0
      assert row["provenance"] in ["reference", "derived", "guess"]
      assert is_binary(row["basis"]) and row["basis"] != ""
      assert Challenge.duration_ms(row["id"]) == row["duration_ms"]
    end
  end
end
