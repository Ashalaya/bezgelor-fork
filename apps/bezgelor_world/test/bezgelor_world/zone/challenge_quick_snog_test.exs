defmodule BezgelorWorld.Zone.ChallengeQuickSnogTest do
  @moduledoc """
  A Quick Snog(lug) (challenge 527, Combat, Ellevar, no flag 0x04): "Kill Mistymurk Snoglugs" starts on its
  first counted kill. Its target is TargetGroup 4023, which lists two units, the Mistymurk Snoglug (33772, 3
  spawns around Mistymurk Shore) and the Mistymurk Slimer (61511). The snoglugs that stand on the shore are
  mostly the Murkshore Snoglug (46054, 17 spawns, the same quest unit Q5698 as 33772, listed with both in the
  quest groups 6500 and 7674): killing one of those started nothing (the 1.2.4 candidate's test page, CH-FIRST-EVENT).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Entity
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  @quick_snog 527
  @mistymurk_snoglug 33_772
  @mistymurk_slimer 61_511
  @murkshore_snoglug 46_054
  # Mistymurk Shore (WorldLocation2 25805), WorldZone 1749 under 328, 75 and Ellevar 37.
  @mistymurk_shore 1749
  @guid 1

  defp effect, do: fn state, _ -> state end

  defp on_the_shore do
    state = %{
      zone_id: 22,
      player_challenges: %{@guid => %{challenges: %Challenge{}, character_id: nil, zones: nil}},
      player_info: %{},
      entities: %{}
    }

    PlayerChallenges.zone_entered(state, @guid, @mistymurk_shore, effect())
  end

  defp kill(state, creature_id) do
    PlayerChallenges.killed(
      state,
      [@guid],
      %Entity{guid: 900, type: :creature, creature_id: creature_id},
      effect()
    )
  end

  defp challenges(state), do: PlayerChallenges.get(state, @guid).challenges

  test "walking onto the shore unlocks the challenge and starts nothing" do
    s = challenges(on_the_shore())
    assert @quick_snog in Challenge.summary(s, 0).unlocked
    assert s.active == %{}
  end

  for {name, cid} <- [
        {"Mistymurk Snoglug", @mistymurk_snoglug},
        {"Mistymurk Slimer", @mistymurk_slimer},
        {"Murkshore Snoglug", @murkshore_snoglug}
      ] do
    test "the first #{name} killed starts A Quick Snog(lug) and counts" do
      s = on_the_shore() |> kill(unquote(cid)) |> challenges()

      # (by the creature's rank, `PlayerChallenges.kill_weight/2`)
      weight = PlayerChallenges.kill_weight(unquote(cid), %Entity{}.level)
      assert weight > 0
      assert_in_delta s.active[@quick_snog].count, weight / Challenge.weight_per_count(@quick_snog), 1.0e-5
    end
  end
end
