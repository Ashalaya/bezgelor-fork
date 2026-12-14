defmodule BezgelorCore.AmbientEmotesTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.AmbientEmotes

  defp always(x), do: fn -> x end

  test "the first emote is drawn within the first gap, not played at once" do
    assert {:wait, at} = AmbientEmotes.step(nil, 4_000, 10_000, always(0.5))
    assert at > 10_000 and at <= 14_001
  end

  test "waits until its time, then plays and schedules 75-125 % of the gap" do
    assert AmbientEmotes.step(12_000, 4_000, 11_000) == {:wait, 12_000}
    assert AmbientEmotes.step(12_000, 4_000, 12_000, always(0.0)) == {:play, 15_000}
    assert AmbientEmotes.step(12_000, 4_000, 12_500, always(0.999)) == {:play, 17_498}
  end

  test "a time overdue by more than a gap is drawn again, not played" do
    assert {:wait, at} = AmbientEmotes.step(12_000, 4_000, 60_000, always(0.25))
    assert at > 60_000
  end

  test "picks by weight" do
    entry = %{gap_ms: 1, emotes: [{35, 3}, {50, 1}]}
    assert AmbientEmotes.pick(entry, always(0.0)) == 35
    assert AmbientEmotes.pick(entry, always(0.74)) == 35
    assert AmbientEmotes.pick(entry, always(0.76)) == 50
  end

  test "a played emote is held 3 s at most, and under half a short gap" do
    assert AmbientEmotes.hold_ms(19_486) == 3_000
    assert AmbientEmotes.hold_ms(6_000) == 3_000
    assert AmbientEmotes.hold_ms(3_001) == 1_500
    assert AmbientEmotes.hold_ms(1) == 1
  end
end
