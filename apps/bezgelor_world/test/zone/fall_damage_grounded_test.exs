defmodule BezgelorWorld.Zone.FallDamageGroundedTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.FallDamage

  @guid 7

  defp state, do: %{player_info: %{@guid => %{}}}

  test "a server move down more than a step reads as mid-air until the server grounds the player" do
    s =
      state()
      |> FallDamage.note_step(@guid, {0.0, 100.0, 0.0})
      |> FallDamage.note_step(@guid, {50.0, 40.0, 0.0})

    assert FallDamage.airborne?(s, @guid)

    s = FallDamage.grounded(s, @guid)
    refute FallDamage.airborne?(s, @guid)

    # The client's next step is judged as usual.
    s = FallDamage.note_step(s, @guid, {50.0, 20.0, 0.0})
    assert FallDamage.airborne?(s, @guid)
  end

  test "grounding a player the zone does not know changes nothing" do
    s = state()
    assert FallDamage.grounded(s, 99) == s
    assert FallDamage.airborne?(s, 99)
  end
end
