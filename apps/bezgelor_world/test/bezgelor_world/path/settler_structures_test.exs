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

  test "the groups the client names no creature for come from the data file" do
    assert [{18_838, 0, 0}] = SettlerStructures.units(group(2619), 0)

    assert [{18_714, 0, 0}, {18_810, 2.5, 0}, {18_813, -2.5, 0}] =
             SettlerStructures.units(group(10), 0)

    assert length(SettlerStructures.units(group(1453), 0)) == 6
    # Savage Coast's Support Drone Station: the Support Drone Container of Crimson Isle.
    assert [{24_925, 0, 0}] = SettlerStructures.units(group(450), 0)
  end

  test "every bank improvement puts up the bank box, for both factions, and it is a banker" do
    # Spell4 40755 "Bank Box - Settler Improvement", the display spell of the bank improvements.
    banks =
      for g <- BezgelorData.Store.list(:path_settler_improvement_groups),
          i = Paths.row(:improvement, g.pathSettlerImprovementIdTier00),
          i != nil and i.spell4IdDisplay == 40_755,
          do: g

    assert length(banks) > 40

    for g <- banks, faction <- [167, 166, nil] do
      assert SettlerStructures.units(g, 0, faction) == [{18_838, 0, 0}], "group #{g.id}"
    end

    assert BezgelorWorld.Bank.banker?(18_838)
  end

  test "the two Grimvault stations written without a dash stand too" do
    # "Settler Template Improvement- Activate -BAzooka- rvn", and the Corruptive Aura's.
    assert SettlerStructures.units(group(2134), 0) == [{47_490, 0, 0}]
    assert SettlerStructures.units(group(2135), 0) == [{47_566, 0, 0}]
  end

  test "a tier whose spell puts up a bar to choose from is cast by using its station only (report 3305)" do
    # Attribute Boost Selector of Everstar Grove, and the Grimvault's Bazooka Dispenser.
    assert SettlerStructures.cast_by_use?(group(732), 0)
    assert SettlerStructures.cast_by_use?(group(2134), 0)
    # Plain buffs go on reaching everyone near the depot: Maximum Health Booster, Shield Charging Booster.
    refute SettlerStructures.cast_by_use?(group(733), 0)
    refute SettlerStructures.cast_by_use?(group(12), 0)
    # Divine Blessings puts up a bar too, but has no station to use.
    assert SettlerStructures.units(group(2165), 0) == []
    refute SettlerStructures.cast_by_use?(group(2165), 0)
    # A tier the group does not have.
    refute SettlerStructures.cast_by_use?(group(732), 3)
  end

  test "every mailbox improvement puts up the mailbox, for both factions" do
    # Spell4 40752 "Mailbox - Settler Improvemnt".
    mailboxes =
      for g <- BezgelorData.Store.list(:path_settler_improvement_groups),
          i = Paths.row(:improvement, g.pathSettlerImprovementIdTier00),
          i != nil and i.spell4IdDisplay == 40_752,
          do: g

    assert length(mailboxes) > 35

    for g <- mailboxes, faction <- [167, 166, nil] do
      assert SettlerStructures.units(g, 0, faction) == [{18_829, 0, 0}], "group #{g.id}"
    end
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
end
