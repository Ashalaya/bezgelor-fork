defmodule BezgelorWorld.Zone.TurretAutoAttackTest do
  @moduledoc """
  A turret whose model is a prop fires the auto-attack its reference ability list names.

  Reports 1423 and 1474 (issue 1065): in Levian Bay (world 1387), Greyshore, the Exile Turrets
  (Creature2 25993, "Levian Bay - Exile Turret - Standard 1 - BigGuns - Auto-Attack Only",
  creation type 13, faction 171, seven captured spawns of entity type 13) could be targeted and
  hit by a level 5 Dominion Medic, but never attacked back and did not keep the player in combat.

  The turret's model (Creature2ModelInfo 5207) sits in the Prop asset folder, so the extracted
  auto-attack table (tools/tbl_extractor `transform_creature_auto_attacks`) gives it 0, an object
  that never fights: it was not a combatant, so it never aggroed and never swung. The archived
  Jabbithole page of 25993 (`creature_abilities.json`, provenance reference) lists one spell,
  "[AUTO-ATTACK](ct) Turret - Auto-Attack - Tier 1" (Spell4 23121, max range 20 m), which the
  ability rotation leaves out as an auto-attack.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Zone.CreatureCombat

  @levian_bay 1387
  @exile_turret 25_993
  @turret_auto_attack 23_121
  @dominion 166
  @ai_turret 13
  @player 10

  # The first captured Levian Bay spawn of the Exile Turret.
  defp turret do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@levian_bay)
    spawn = Enum.find(spawns, &(&1.creature_id == @exile_turret))
    assert spawn, "no captured spawn of #{@exile_turret} in world #{@levian_bay}"

    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: @exile_turret,
        display_info: spawn.display_info,
        faction: spawn.faction1,
        level: 5,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{
        faction1: spawn.faction1,
        faction2: spawn.faction2,
        entity_type: spawn.entity_type
      }
    }
  end

  # The reporter: a level 5 Dominion player `distance` m away.
  defp dominion_player(distance),
    do: %{
      @player => %{
        position: {distance, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @dominion,
        level: 5,
        alive?: true,
        connection: nil
      }
    }

  test "the Levian Bay Exile Turret is an AI turret hostile to Dominion players" do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@levian_bay)
    turrets = Enum.filter(spawns, &(&1.creature_id == @exile_turret))
    assert length(turrets) == 7
    assert Enum.all?(turrets, &(&1.entity_type == @ai_turret and &1.faction1 == 171))
    assert Faction.disposition(171, @dominion) == :hostile
  end

  test "the Exile Turret swings the turret auto-attack its ability list names" do
    assert CreatureCombat.auto_attacks(@exile_turret) == [@turret_auto_attack]
    assert CreatureCombat.combatant?(turret())
  end

  test "the Exile Turret aggroes on a Dominion player nearby" do
    assert CreatureCombat.aggro_target(turret(), dominion_player(10.0), {0.0, 0.0, 0.0}) ==
             @player
  end

  test "in combat, the Exile Turret fires at a Dominion player 15 m away and does not move" do
    players = dominion_player(15.0)
    c = turret()
    c = CreatureCombat.entered_combat(%{c | ai: AI.enter_combat(c.ai, @player)}, {0.0, 0.0, 0.0})

    {c, spells} =
      Enum.reduce(0..10, {c, []}, fn i, {c, acc} ->
        {c, casts} = CreatureCombat.tick(c, players, 100_000 + i * 500)
        assert Map.get(c, :move) == nil
        {c, acc ++ for({_, r} <- casts, id = Map.get(r, :spell4_id), is_integer(id), do: id)}
      end)

    assert c.ai.state == :combat
    assert @turret_auto_attack in spells
  end

  test "a unit on the invisible model stays an object, whatever auto-attack its list names" do
    # Invisible Unit for Aethros Non-Combat (32937, model 2956, the invisible model): its
    # Jabbithole list names Aethros' own auto-attacks.
    assert CreatureCombat.auto_attacks(32_937) == []
  end
end
