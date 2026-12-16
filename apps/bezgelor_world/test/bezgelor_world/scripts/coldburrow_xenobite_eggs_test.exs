defmodule BezgelorWorld.Scripts.ColdburrowXenobiteEggsTest do
  @moduledoc """
  "Xenobite Egg Smasher" (challenge 107, Coldburrow Cavern) counts kills of the Xenobite Eggs
  (Creature2 12836), and nothing broke them: they have no activate spell and players walk over them.
  Walking over one (`BezgelorWorld.Scripts.ColdburrowXenobiteEggs`) now kills it for that player.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.ColdburrowXenobiteEggs, as: Eggs

  test "a living player who walks over an egg kills it, credited to them" do
    assert [{:hurt, :self, amount, 42}] = Eggs.on_enter_range(%{guid: 42, alive?: true}, nil)
    assert amount >= 1_000_000
  end

  test "a dead player breaks nothing" do
    assert :ok = Eggs.on_enter_range(%{guid: 42, alive?: false}, nil)
  end

  test "the range is a step" do
    assert Eggs.smash_range() == 2.0
  end
end
