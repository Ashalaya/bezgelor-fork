defmodule BezgelorWorld.Spell.CreatureTeleportTest do
  @moduledoc """
  A Teleport moves a creature only when its script asked for that spell (`teleport_to`). Many dungeons' ability data and
  scripts name Teleport spells that have never moved a creature here, and a WorldLocation may be in another world, so
  moving every creature a Teleport lands on is not done (designed).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  # Gromka's Teleport (Top): WorldLocation 48386, on its caster.
  @teleport 76_207
  # Stormtalon's Lair: a Teleport on its caster, WorldLocation 31833.
  @other 41_560

  @boss %{
    guid: 0x4000_0200,
    type: :creature,
    entity_type: 0,
    position: {0.0, 0.0, 0.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 1322,
    difficulty: 0,
    level: 10,
    health: 40_000,
    max_health: 40_000,
    shield: 0,
    max_shield: 0,
    properties: %{35 => 1_000.0, 36 => 1_000.0},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  defp moves(spell4_id, unit) do
    world = %{units_near: fn _, _ -> [unit] end, unit: fn _ -> unit end, random: fn _, to -> to end}
    {caster, started} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, target_id: unit.guid, user_initiated: false}, unit, 0)
    run(caster, unit, world, started, 0, [])
  end

  # (a multiphase cast: run each scheduled execution)
  defp run(caster, unit, world, actions, n, found) do
    found = found ++ for({:teleport_unit, _, position} <- actions, do: position)

    case Enum.find(actions, &match?({:schedule, _, _}, &1)) do
      {:schedule, ms, id} when n < 20 ->
        {caster, next} = Caster.execute(caster, id, unit, (n + 1) * max(ms, 500), world)
        run(caster, unit, world, next, n + 1, found)

      _ ->
        found
    end
  end

  test "a creature a Teleport lands on stays where it is unless its script asked for it" do
    assert moves(@other, @boss) == []
    assert moves(@teleport, @boss) == []
    # (asking for one spell is not asking for another)
    assert moves(@other, Map.put(@boss, :teleport_to, %{@teleport => :location})) == []
  end

  test "one that asked is moved: to the spell's WorldLocation, or to the place it named" do
    assert [{x, _, z}] = moves(@teleport, Map.put(@boss, :teleport_to, %{@teleport => :location}))
    refute {x, z} == {0.0, 0.0}
    assert moves(@teleport, Map.put(@boss, :teleport_to, %{@teleport => {1.0, 2.0, 3.0}})) == [{1.0, 2.0, 3.0}]
  end
end
