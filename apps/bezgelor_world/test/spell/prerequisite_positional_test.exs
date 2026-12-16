defmodule BezgelorWorld.Spell.PrerequisitePositionalTest do
  @moduledoc """
  Prerequisite types 108 (PositionalRequirement: where the other unit stands round the unit) and
  60 (the stacks of an aura that the other unit put on the unit), and which target prerequisites
  the caster checks (`Prerequisite.handled?/1`).

  Type 108 reads PositionalRequirement.json: extract it from your client (`tools/extract/`); an
  extraction without it fails the Equal assertions.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Spell.Prerequisite

  # 5734 / 5735: PositionalRequirement 53 (angleCenter 180, angleRange 140), Equal / NotEqual.
  @inside 5734
  @outside 5735

  @target %{guid: 1, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

  defp caster_at(position), do: %{guid: 2, position: position, rotation: {0.0, 0.0, 0.0}}

  describe "type 108" do
    test "the other unit inside the cone meets Equal, not NotEqual" do
      caster = caster_at({0.0, 0.0, 5.0})
      assert Prerequisite.met?(@inside, @target, caster)
      refute Prerequisite.met?(@outside, @target, caster)
    end

    test "the other unit outside the cone meets NotEqual, not Equal" do
      for position <- [{0.0, 0.0, -5.0}, {5.0, 0.0, 0.0}] do
        caster = caster_at(position)
        refute Prerequisite.met?(@inside, @target, caster)
        assert Prerequisite.met?(@outside, @target, caster)
      end
    end

    test "with no other unit, Equal fails and NotEqual holds" do
      refute Prerequisite.met?(@inside, @target)
      assert Prerequisite.met?(@outside, @target)
    end

    # Zone.Creatures: a creature that wandered faces along its last leg, as its clients draw it,
    # not the way it was spawned facing (Impale's behind cone read the spawn facing).
    test "a creature that walked a path is measured from the facing it ended with" do
      from = {0.0, 0.0, 0.0}
      # Walked along +X: the client's yaw atan2(-dx, -dz) is -pi/2.
      path = [{5.0, 0.0, 0.0}, {10.0, 0.0, 0.0}]
      rotation = CreatureMovement.path_end_rotation(path, from, {0.0, 0.0, 0.0})
      assert_in_delta elem(rotation, 0), -:math.pi() / 2, 1.0e-9

      walked = %{@target | position: {10.0, 0.0, 0.0}, rotation: rotation}
      # Behind it (where it came from) and in front of it (where it was going).
      assert Prerequisite.met?(@inside, walked, caster_at({5.0, 0.0, 0.0}))
      refute Prerequisite.met?(@inside, walked, caster_at({15.0, 0.0, 0.0}))
      assert Prerequisite.met?(@outside, walked, caster_at({15.0, 0.0, 0.0}))

      # The spawn facing (yaw 0) put the same two casters at its side, behind neither.
      spawned = %{walked | rotation: {0.0, 0.0, 0.0}}
      refute Prerequisite.met?(@inside, spawned, caster_at({5.0, 0.0, 0.0}))
    end

    test "a path with no leg keeps the facing" do
      assert CreatureMovement.path_end_rotation([], {1.0, 0.0, 1.0}, {0.5, 0.1, 0.2}) ==
               {0.5, 0.1, 0.2}

      assert CreatureMovement.path_end_rotation(
               [{1.0, 3.0, 1.0}],
               {1.0, 0.0, 1.0},
               {0.5, 0.1, 0.2}
             ) ==
               {0.5, 0.1, 0.2}

      # One point: the leg is from where it stood; pitch and roll are kept.
      assert {yaw, 0.1, 0.2} =
               CreatureMovement.path_end_rotation(
                 [{1.0, 0.0, -4.0}],
                 {1.0, 0.0, 1.0},
                 {0.5, 0.1, 0.2}
               )

      assert_in_delta yaw, 0.0, 1.0e-9
    end
  end

  describe "handled?/1" do
    test "every condition has a rule, through nested prerequisites" do
      assert Prerequisite.handled?(@inside)
      assert Prerequisite.handled?(7667)
      # 281: one condition of type 38, which has no rule.
      refute Prerequisite.handled?(281)
      # 634: one condition of type 47, which has no rule.
      refute Prerequisite.handled?(634)
      # 3657: OtherPrerequisite (11) of two rows, one with a type 47 condition.
      refute Prerequisite.handled?(3657)
      # 710: OtherPrerequisite (11) of 708 and 709, whose conditions are type 38.
      refute Prerequisite.handled?(710)
      refute Prerequisite.handled?(0)
      refute Prerequisite.handled?(nil)
    end
  end

  describe "type 60" do
    # 7667: stacks < 2, 7668: stacks = 2, of Spell4 29994, counted for the other unit only.
    test "only the other unit's stacks count" do
      mine = %{aura_caster_stacks: %{{29_994, 2} => 2}}
      someone_elses = %{aura_caster_stacks: %{{29_994, 3} => 2}}
      caster = caster_at({0.0, 0.0, 0.0})

      assert Prerequisite.met?(7668, mine, caster)
      refute Prerequisite.met?(7667, mine, caster)
      refute Prerequisite.met?(7668, someone_elses, caster)
      assert Prerequisite.met?(7667, someone_elses, caster)
    end
  end
end
