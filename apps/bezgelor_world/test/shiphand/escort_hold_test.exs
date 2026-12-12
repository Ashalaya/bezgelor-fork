defmodule BezgelorWorld.Shiphand.EscortHoldTest do
  @moduledoc """
  The hold of a shiphand escort that waits for its wave (`wait_for_waves` in its block): at an anchor where a wave spawned,
  the escort stays while a creature of the wave lives, and walks on when the wave is dead or `wave_wait_max_ms` has passed
  since the arrival (default 90 s). The decision is `Shiphand.escort_hold?/4`; the zone is not needed.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.Shiphand

  @hold %{tag: :escort_wave_1, since: 10_000}

  describe "a living wave holds the escort at its anchor" do
    test "a creature of the wave is alive within the time: the escort holds" do
      assert Shiphand.escort_hold?(@hold, %{}, 11_000, true)
    end

    test "the hold lasts the whole default wait" do
      assert Shiphand.escort_hold?(@hold, %{}, 10_000 + 89_999, true)
    end
  end

  describe "a dead or absent wave releases the escort" do
    test "no creature of the wave is alive: the escort walks on at once" do
      refute Shiphand.escort_hold?(@hold, %{}, 11_000, false)
    end
  end

  describe "the timeout releases the escort" do
    test "at the default 90 s the escort walks on even though the wave lives" do
      refute Shiphand.escort_hold?(@hold, %{}, 10_000 + 90_000, true)
    end

    test "a block's wave_wait_max_ms replaces the default" do
      e = %{"wave_wait_max_ms" => 5_000}
      assert Shiphand.escort_hold?(@hold, e, 14_999, true)
      refute Shiphand.escort_hold?(@hold, e, 15_000, true)
    end
  end
end
