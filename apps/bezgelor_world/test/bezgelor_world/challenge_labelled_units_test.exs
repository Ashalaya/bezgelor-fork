defmodule BezgelorWorld.ChallengeLabelledUnitsTest do
  @moduledoc """
  Seven General challenges count the uses of units that no table ties to them but the units' own
  Creature2 label ("Dominion Bio-Mech Security - Challenge 504 - Ellevar T2E2 - KLW"): their target
  is nothing a unit can match, and they have no reward pane. Dig Site Security (504, GitHub #2329)
  has as target the number 3513, a group of two Pell factions and an unused Esper spell, so no light
  counted; the others have no target and were read as "reach the indicator". Retail recordings show
  the count: 0/4 at the start of 504, 1/6 at the first use of 467, 505 and 710, 1/4 for 185.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Challenge

  # challenge => {units, first tier}. The two Hot Feet (952, 954) share their Fire Motes: the world
  # data has one Creature2 in both halls.
  @challenges %{
    185 => {[21_185, 21_187], 4},
    467 => {[31_600], 6},
    504 => {[33_146], 4},
    505 => {[33_152], 6},
    710 => {[41_173], 6},
    952 => {[45_263, 45_271], 10},
    954 => {[45_263, 45_271], 10}
  }

  defp active(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 1_000, %{force: true})
    s
  end

  defp use_unit(s, creature_id, now \\ 2_000),
    do: Challenge.event(s, {:activate, creature_id, Challenge.creature_groups(creature_id)}, now)

  for {id, {units, first_tier}} <- @challenges, unit <- units do
    test "challenge #{id} counts the use of #{unit}" do
      id = unquote(id)
      assert %{type: 2, tiers: [unquote(first_tier) | _]} = Challenge.info(id)

      {s, _} = use_unit(active(id), unquote(unit))
      assert s.active[id].count == 1
    end
  end

  test "another unit's use does not count, nor does Green Thumb's spoiled vegetable" do
    for {id, _} <- @challenges, unit <- [26_462, 21_186, 21_188] do
      {s, _} = use_unit(active(id), unit)
      assert s.active[id].count == 0, "challenge #{id} counted #{unit}"
    end
  end

  test "the last tier of Dig Site Security completes it" do
    {s, out} =
      Enum.reduce(1..8, {active(504), []}, fn n, {s, _} -> use_unit(s, 33_146, 2_000 + n) end)

    assert s.active == %{}
    assert Enum.any?(out, &match?({:reward, 504, 2, _gold}, &1))
  end

  test "standing at the indicator does not complete a challenge that counts uses" do
    for {id, _} <- @challenges do
      info = Challenge.info(id)
      {:ok, wl} = BezgelorData.get_world_location(info.indicator)

      {s, _} =
        Challenge.tick(active(id), 2_000, %{
          zones: [info.zone_id, info.restriction_zone],
          position: {wl.position0, wl.position1, wl.position2}
        })

      assert %{count: 0} = s.active[id], "challenge #{id} was completed at its indicator"
    end
  end

  test "a lit light is not made a foe by the challenge" do
    refute BezgelorWorld.Faction.kill_target?(33_146)
  end

  test "a challenge with a spell target or a reward pane keeps it; a race keeps its indicator" do
    # Radish Pull (521) counts its pull; Can You Dig It? (508) is a timed search.
    {s, _} = use_unit(active(521), 33_717)
    assert s.active[521].count == 0

    {s, _} = use_unit(active(508), 33_475)
    assert s.active[508].count == 0
  end
end
