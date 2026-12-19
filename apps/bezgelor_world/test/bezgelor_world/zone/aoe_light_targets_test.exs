defmodule BezgelorWorld.Zone.AoeLightTargetsTest do
  @moduledoc """
  `Spell.AoeTargets.select/4` through a running zone's spell world: its search goes through the
  zone's `units_near_where`, so it builds whole only the creatures and players inside the area's
  shape. The targets must be the ones the search over whole units took (main before the change,
  `Test.LightTargets.old_aoe_select/4`, here given the same zone world without
  `units_near_where`): the same units in the same order, with the same cap.
  """
  use BezgelorDb.DataCase

  @moduletag no_client_data: :database

  import BezgelorWorld.Test.CallCount

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.{AoeTargets, Unit}
  alias BezgelorWorld.Test.LightTargets
  alias BezgelorWorld.Zone.Instance

  @first_spell 990_300_001
  @spells 64
  @centre {100.0, 0.0, 100.0}
  @players 12

  setup do
    {_ids, cleanup} = LightTargets.insert_aoe_spells(@first_spell, @spells, 2)
    on_exit(cleanup)
    {:ok, state: LightTargets.zone_state(players: @players, creatures: 80, radius: 14.0, seed: 3)}
  end

  defp can_hurt(unit, caster) do
    Map.get(unit, :alive?, true) and (Map.get(unit, :health, 1) || 0) > 0 and
      Faction.can_attack?(Map.get(caster, :faction, 166), Map.get(unit, :faction, 166))
  end

  defp casts(world, n) do
    :rand.seed(:exsss, {5, 6, 7})

    for i <- 1..n do
      caster =
        world.unit.(0x2000_0000 + rem(i, @players) + 1)
        |> Map.put(:rotation, {:rand.uniform() * 6.3 - 3.15, 0.0, 0.0})

      point =
        case rem(i, 3) do
          0 -> caster.position
          _ -> LightTargets.around(@centre, :rand.uniform() * 16.0, :rand.uniform() * 6.3)
        end

      spell4 = %{
        id: @first_spell + rem(i, @spells),
        base_spell_id:
          Enum.random([
            0,
            LightTargets.base_foes(),
            LightTargets.base_foes(),
            LightTargets.base_allies()
          ])
      }

      {%{ground_position: point, spell4: spell4}, caster, i}
    end
  end

  defp seeded(i, fun) do
    :rand.seed(:exsss, {i, 1, 2})
    fun.()
  end

  test "the zone's search takes the units the old search took, in the same order", %{state: state} do
    world = Instance.spell_world(state)
    whole = Map.delete(world, :units_near_where)

    results =
      for {cast, caster, i} <- casts(world, 600) do
        new = seeded(i, fn -> AoeTargets.select(cast, caster, world, &can_hurt/2) end)
        old = seeded(i, fn -> LightTargets.old_aoe_select(cast, caster, whole, &can_hurt/2) end)
        assert new == old, "cast #{i}: #{inspect(cast)}"
        new
      end

    # Creatures and players are taken, some casts take none and some many.
    taken = List.flatten(results)
    assert Enum.any?(taken, &(&1.type == :player))
    assert Enum.any?(taken, &(&1.type == :creature))
    assert Enum.any?(results, &(&1 == []))
    assert Enum.any?(results, &(length(&1) > 5))
  end

  test "only the creatures and players inside the shape are built whole", %{state: state} do
    world = Instance.spell_world(state)
    whole = Map.delete(world, :units_near_where)

    {old_built, new_built} =
      for {cast, caster, i} <- casts(world, 200), reduce: {0, 0} do
        {old_total, new_total} ->
          # What the shape keeps, from the units near (built here outside the counts).
          max = BezgelorData.Store.spell4_aoe_target_constraints(cast.spell4.id).maxRange
          near = whole.units_near.(cast.ground_position, max + 20.0)
          kept = LightTargets.aoe_shape_kept(cast, caster, near)
          kept_creatures = Enum.count(kept, &(&1.type == :creature))
          kept_players = Enum.count(kept, &(&1.type == :player))

          {{_, creatures}, players} =
            calls({Unit, :from_player, 6}, fn ->
              calls({Unit, :from_creature, 1}, fn ->
                seeded(i, fn -> AoeTargets.select(cast, caster, world, &can_hurt/2) end)
              end)
            end)

          assert creatures == kept_creatures, "cast #{i}"
          assert players == kept_players, "cast #{i}"

          {{_, old_creatures}, old_players} =
            calls({Unit, :from_player, 6}, fn ->
              calls({Unit, :from_creature, 1}, fn ->
                seeded(i, fn -> LightTargets.old_aoe_select(cast, caster, whole, &can_hurt/2) end)
              end)
            end)

          assert old_creatures + old_players == length(near)
          {old_total + old_creatures + old_players, new_total + creatures + players}
      end

    assert new_built < old_built, "built #{new_built} of #{old_built}"
  end
end
