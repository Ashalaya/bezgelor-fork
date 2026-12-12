defmodule BezgelorWorld.MixingMayhemDrinkTest do
  @moduledoc """
  The taste-test step of "Mixing Mayhem" (9586, Thayd): objective 18316 is a SucceedCSI on the Festive
  Mystery Drink (Creature2 63439), with no TargetGroup, so the drink has to stand in the world for the step
  to be taken. No captured spawn and no generated one placed it (the generator skipped 9586 as a repeatable
  quest), so players who had gathered the ingredients had nothing to drink (production reports 1307, 1970).

  The drink stands at the step's objective marker, WorldLocation2 46903 (3703.38, -834.42, -1648.09, world 51), on the
  ground under it: the marker is 4 m over the terrain (-838.4), where the players stand (the festival deck of the
  captured units is not in the client's world).
  The switch `config :bezgelor_world, mixing_mayhem_drink: false` takes it out again.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.DesignedSpawns

  @drink 63_439
  @world_thayd 51
  # WorldLocation2 46903, the marker of objective 18316.
  @marker [3703.38, -834.425, -1648.089]
  # The reporting player of report 1307 stood at 3702.9 -838.4 -1647.5: well inside the client's 5 m reach.
  @client_reach 5.0

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  defp drinks(world),
    do: for(s <- DesignedSpawns.for_world(world), s.creature_id == @drink, do: s)

  test "the Festive Mystery Drink stands at the taste-test marker of Mixing Mayhem, on the ground" do
    assert [drink] = drinks(@world_thayd)
    assert drink.designed == true
    assert drink.quest_id == 9586
    [x, y, z] = drink.position
    [mx, my, mz] = @marker
    assert :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) < 1.0
    # The marker is 4 m over the terrain; the drink stands on it (-838.4).
    assert my - y > 3.0
    assert_in_delta y, -838.42, 0.5
  end

  test "the drink is within the client's reach of where the reporting player stood" do
    assert [drink] = drinks(@world_thayd)
    assert dist(drink.position, [3702.9, -838.4, -1647.5]) < @client_reach
  end

  test "the switch mixing_mayhem_drink: false takes the drink out and nothing else" do
    before = for s <- DesignedSpawns.for_world(@world_thayd), do: s.creature_id
    assert @drink in before

    Application.put_env(:bezgelor_world, :mixing_mayhem_drink, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :mixing_mayhem_drink) end)

    assert drinks(@world_thayd) == []
    # The other designed spawns of Thayd are not switched.
    assert length(DesignedSpawns.for_world(@world_thayd)) == length(before) - 1
  end
end
