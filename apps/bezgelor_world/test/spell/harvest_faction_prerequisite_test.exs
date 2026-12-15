defmodule BezgelorWorld.Spell.HarvestFactionPrerequisiteTest do
  @moduledoc """
  The gathering tools' damage rows name their node by faction (client Prerequisite 29471-29474,
  type 4) and their cast targets by TargetGroup (35898-35900, groups of type 3, a faction list).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Prerequisite

  @mining 876
  @plant 994
  @tree 995
  @relic 996

  defp node_unit(faction), do: %{guid: 1, type: :creature, faction: faction, creature_id: 18_563}

  test "each tool row's faction prerequisite holds for its own node only" do
    for {prerequisite, faction} <- [{29_471, @mining}, {29_472, @relic}, {29_473, @tree}, {29_474, @plant}] do
      assert Prerequisite.handled?(prerequisite)
      assert Prerequisite.met?(prerequisite, node_unit(faction))

      for other <- [@mining, @plant, @tree, @relic] -- [faction],
          do: refute(Prerequisite.met?(prerequisite, node_unit(other)), "#{prerequisite} on #{other}")
    end
  end

  test "a faction condition on any other faction reads the unit's current faction too" do
    # 62 of the type 4 rows name a player faction (166, 167, ...): the client compares the current
    # faction whatever the value (0x14049c620).
    id = first_faction_prerequisite(167)
    {:ok, _flags, conditions} = Prerequisite.trace(id, %{faction: 167})
    assert Enum.any?(conditions, &match?({{4, _, _, 167}, true}, &1))
    assert Prerequisite.handled?(id)
  end

  test "the tools' target groups hold their node factions and plants" do
    for {prerequisite, faction} <- [{35_899, @mining}, {35_900, @tree}, {35_898, @relic}] do
      assert Prerequisite.met?(prerequisite, node_unit(faction))
      assert Prerequisite.met?(prerequisite, node_unit(@plant))
      refute Prerequisite.met?(prerequisite, node_unit(219))
    end

    refute Prerequisite.met?(35_899, node_unit(@tree))
  end

  defp first_faction_prerequisite(value) do
    Enum.find_value(1..40_000, fn id ->
      with {:ok, row} <- BezgelorData.Store.get_prerequisite(id),
           4 <- row[:prerequisiteTypeId0],
           ^value <- row[:value0],
           do: id,
           else: (_ -> nil)
    end)
  end
end
