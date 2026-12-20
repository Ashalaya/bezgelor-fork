defmodule BezgelorWorld.Path.SettlerStructuresTest do
  @moduledoc """
  What a Settler improvement puts up beside its depot (`BezgelorWorld.Path.SettlerStructures`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths
  alias BezgelorWorld.Path.SettlerStructures

  defp group(id), do: Paths.row(:improvement_group, id)

  test "the creature whose activation spell is the tier's display spell, the tier's own first" do
    # Attribute Boost Selector (Everstar Grove): "Basic Attribute Enhancement Station".
    assert [{25_697, 0, 0}] = SettlerStructures.units(group(732), 0)
    # Maximum Health Booster: "Basic Max Health Station", not the Northern Wilds' Medical Station.
    assert [{25_864, 0, 0}] = SettlerStructures.units(group(733), 0)
    # Shield Charging Booster (Settler's Reach).
    assert [{25_873, 0, 0}] = SettlerStructures.units(group(12), 0)
  end

  test "the builder's side picks the side's creature, also where the designers wrote \"Dom\"" do
    # Harvest Guide (Wilderrun, Rotwood): "... Tier1 Exile ..." 21114 and "... Tier1 Dom ..." 23081.
    assert [{21_114, 0, 0}] = SettlerStructures.units(group(2282), 0, 167)
    assert [{23_081, 0, 0}] = SettlerStructures.units(group(2282), 0, 166)
    assert [{25_852, 0, 0}] = SettlerStructures.units(group(2282), 1, 166)
    assert [{25_854, 0, 0}] = SettlerStructures.units(group(2282), 2, 166)
  end

  test "the groups the client names no creature for come from the data file" do
    assert [{18_838, 0, 0}] = SettlerStructures.units(group(2619), 0)

    assert [{18_714, 0, 0}, {18_810, 2.5, 0}, {18_813, -2.5, 0}] =
             SettlerStructures.units(group(10), 0)

    assert length(SettlerStructures.units(group(1453), 0)) == 6
  end

  test "on a ring round the depot, each group of the depot at its own angle" do
    g = group(11)
    groups = Paths.improvement_groups_for_depot(g.creature2IdDepot)
    # Settler's Reach's depot, where its groups' display point (WorldLocation2 17552) is.
    depot = {4253.0, -742.0, -5661.0}

    places = for g <- groups, do: SettlerStructures.place(g, groups, depot)
    assert length(Enum.uniq(places)) == length(groups)

    for {x, _y, z} <- places do
      assert_in_delta :math.sqrt((x - 4253.0) ** 2 + (z + 5661.0) ** 2),
                      SettlerStructures.radius(),
                      0.01
    end
  end

  # The Pikefall Expedition depot in Algoroc (world 51), as captured.
  @pikefall {2947.594, -971.8744, -3853.08}

  test "a tier the client names nothing for stands where Jabbithole's users saw it" do
    # Quartermaster (group 1425): its display spell 40746 "Merchant - Settler Improvemnt - JGP -
    # Tier 1" has no effect and no creature names it. Quartermaster Dorne was seen 10 units away.
    assert [{35_745, {x, _y, z}}] = SettlerStructures.sighted(1425, 0, 51, @pikefall)
    assert_in_delta x, 2957.0, 0.5
    assert_in_delta z, -3856.0, 0.5

    # The second tier is Dorne's "Tier 2" row.
    assert [{52_446, _}] = SettlerStructures.sighted(1425, 1, 51, @pikefall)

    # Only beside that depot, in that world.
    assert SettlerStructures.sighted(1425, 0, 51, {0.0, 0.0, 0.0}) == []
    assert SettlerStructures.sighted(1425, 0, 22, @pikefall) == []
  end

  test "a sighted unit is put up at its sighting, facing the depot" do
    assert [{35_745, {x, _y, z}, yaw}] =
             SettlerStructures.stand(%{id: 1425}, 0, 167, [], @pikefall, 51)

    assert_in_delta x, 2957.0, 0.5
    assert_in_delta z, -3856.0, 0.5
    {dx, _, dz} = @pikefall
    assert_in_delta yaw, :math.atan2(dx - x, dz - z), 1.0e-6
  end

  test "a bank no one saw beside its depot gets the box every sighted bank was" do
    # Digitally Linked Banking Box at Zin's Landing (Auroria, depot 26351): no sighting there, but all
    # 41 sighted tiers of its display spell (40755, "Bank Box - Settler Improvement") were box 18838.
    zins_landing = {-3482.01, -977.092, -6071.55}
    assert [] = SettlerStructures.sighted(2620, 0, 1387, zins_landing)
    assert [{18_838, 0, 0}] = SettlerStructures.units(group(2620), 0)

    groups = Paths.improvement_groups_for_depot(26_351)

    assert [{18_838, {_, _, _}, _yaw}] =
             SettlerStructures.stand(group(2620), 0, 167, groups, zins_landing, 1387)

    # The Royal Collegium Camp beside it has neither a creature nor an agreed unit: nothing goes up.
    assert [] = SettlerStructures.units(group(468), 0)
  end

  test "a station beside a depot in an interior stands on its floor, not on the terrain above" do
    # Star-Comm Station (Levian Bay, depot 26502) is in the Elder Vault, under the hill: its three
    # stations (Attribute 482, Healing 483, Experience 484) went up on the hilltop's terrain, out of
    # sight of the players at the depot.
    star_comm = {-2678.272, -1326.34, -5912.436}
    groups = Paths.improvement_groups_for_depot(26_502)

    for id <- [482, 483, 484] do
      assert [{_creature, {x, y, z}, _yaw}] =
               SettlerStructures.stand(group(id), 0, 166, groups, star_comm, 1387)

      assert_in_delta y, -1326.34, 6.0
      assert :math.sqrt((x + 2678.272) ** 2 + (z + 5912.436) ** 2) < 8.0
    end
  end

  test "a station beside a depot on a floor above the terrain stands on that floor" do
    # Fort Vigilance (Wilderrun, world 22): its structures stood in the ground (playtest).
    fort = {1248.222, -717.2263, -1967.276}
    groups = Paths.improvement_groups_for_depot(48_020)

    for id <- [2146, 2147, 2148, 2149] do
      for {_creature, {_x, y, _z}, _yaw} <-
            SettlerStructures.stand(group(id), 0, 166, groups, fort, 22) do
        assert y > -717.2263 - 2.0
      end
    end
  end

  test "a place a tester chose beside a depot puts the structure there" do
    fort = {1248.222, -717.2263, -1967.276}
    groups = Paths.improvement_groups_for_depot(48_020)

    assert [{23_081, {x, y, z}, _yaw}] =
             SettlerStructures.stand(group(2147), 0, 166, groups, fort, 22)

    assert {x, y, z} == {1242.24, -717.26, -1966.66}

    assert [{_booster, {1245.29, -717.23, -1970.2}, _}] =
             SettlerStructures.stand(group(2149), 0, 166, groups, fort, 22)
  end

  test "a buff the client gives by using its station is not cast on the players near the depot" do
    # Basic Shield Capacity Booster 25867 (2 s activation) and the Attribute station 25697 stand for
    # their spells; the vendors' display spell (40746) has none.
    assert SettlerStructures.station?(31_497)
    assert SettlerStructures.station?(31_308)
    refute SettlerStructures.station?(40_746)
    refute SettlerStructures.station?(0)
  end
end
