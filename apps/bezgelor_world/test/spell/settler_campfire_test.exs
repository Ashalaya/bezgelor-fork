defmodule BezgelorWorld.Spell.SettlerCampfireTest do
  @moduledoc """
  The Settler's Campfire path ability (Spell4Base 18975; tiers 32759, 32771, 32772) with the
  client's tables. Its only row that puts anything in the world is a SettlerCampfire row
  (Spell4Effects type 0x69, `dataBits00` the tier, `durationTime` 1 hour); the visible fire is
  the Creature2 "Settler's Campfire - Tier N" (28142, 28161, 28162), whose activate spell is the
  same tier of "Settler's Campfire - Activate Buff". Report: the ability went on cooldown and no
  fire appeared.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, EffectCoverage, FieldUnit, PlayerProperties}

  # Spell4Effects type SettlerCampfire (NexusForever SpellEffectType 0x69).
  @settler_campfire 0x69

  @tiers [{32_759, 28_142, 32_766}, {32_771, 28_161, 32_777}, {32_772, 28_162, 32_778}]

  @pos {100.0, 0.0, 100.0}
  @yaw 0.25
  @point {112.0, 0.5, 100.0}

  defp player do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 34,
      health: 3000,
      max_health: 3000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 34),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      # The open world: the cast is refused on PvP maps and in one sub-zone (prerequisite 17449), and a zone
      # always names its player's map and sub-zone.
      world_id: 426,
      world_zone_id: 35
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        low, _high -> low
      end
    }
  end

  defp rows(spell4_id),
    do: for(e <- Store.get_spell4_effects(spell4_id), e.effectType == @settler_campfire, do: e)

  test "the data: each tier has one SettlerCampfire row; its fire's activate spell is the same tier's buff" do
    for {{spell4_id, creature_id, activate}, tier} <- Enum.with_index(@tiers) do
      {:ok, spell4} = Store.get_spell4_for_tier(18_975, tier + 1)
      assert spell4.id == spell4_id
      assert [row] = rows(spell4_id)
      assert row.durationTime == 3_600_000
      assert (Map.get(row, :dataBits00) || 0) == tier

      {:ok, creature} = BezgelorData.get_creature(creature_id)
      assert creature.description == "Settler's Campfire - Tier #{tier + 1}"
      assert hd(creature.spells) == activate
      {:ok, buff} = Store.get(:spells, activate)
      assert buff.base_spell_id == 18_982 and buff.tier_index == tier + 1
    end
  end

  test "a cast placed 12 m away puts the tier's campfire at the point for an hour" do
    for {spell4_id, creature_id, _activate} <- @tiers do
      {caster, actions} =
        Caster.cast(
          Caster.new(),
          %{spell4_id: spell4_id, client_cast_id: 7, ground_position: @point},
          player(),
          1_000
        )

      field = hd(for {:spawn_field_unit, field} <- actions, do: field)
      id = hd(for {:schedule, _, id} <- actions, do: id)

      {_caster, actions} =
        Caster.execute(caster, id, player(), 1_000, world([player(), FieldUnit.unit(field)]))

      owner = player().guid

      assert [{:summon_creature, ^owner, summon}] =
               for({:summon_creature, _, _} = a <- actions, do: a)

      assert %{
               creature_id: ^creature_id,
               count: 1,
               position: @point,
               duration_ms: 3_600_000,
               source_spell4_id: ^spell4_id
             } = summon
    end
  end

  test "the row is handled" do
    for {id, _, _} <- @tiers, row <- rows(id), do: assert(EffectCoverage.outcome(row) == :handled)
  end
end
