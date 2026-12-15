defmodule BezgelorWorld.Spell.NodeHitReactionTest do
  @moduledoc """
  A dug-in mining node plays no hit reaction: the reaction stands the crab model up out of the ground
  (Spell.Caster.hit_reactions?/1, which takes bit 0x4 off the node's TargetInfo in a Go).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  # Iron Node, dug in (priv/data/burrowed_harvest_nodes.json).
  @iron_node 18_563

  test "a dug-in node gets no hit reactions" do
    refute Caster.hit_reactions?(%{entity_type: 5, creature_id: @iron_node})
    refute Caster.hit_reactions?(%{entity_type: 5, creature_id: @iron_node, scurried?: false})
  end

  test "a node that dug itself out reacts as the crab it is" do
    assert Caster.hit_reactions?(%{entity_type: 5, creature_id: @iron_node, scurried?: true})
  end

  test "other units keep their hit reactions" do
    # A harvest unit that is not a dug-in node (a plant), a creature, a player.
    assert Caster.hit_reactions?(%{entity_type: 5, creature_id: 1})
    assert Caster.hit_reactions?(%{entity_type: 0, creature_id: @iron_node})
    assert Caster.hit_reactions?(%{type: :player, guid: 7})
  end
end
