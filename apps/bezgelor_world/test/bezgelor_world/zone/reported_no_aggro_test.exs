defmodule BezgelorWorld.Zone.ReportedNoAggroTest do
  @moduledoc """
  Three creatures reported as not attacking the players who came close (reports 815, 1658 and 1797),
  spawned from the captured world data as the zone spawns them, with a player of the reporter's level and
  faction standing 3 m away (`CreatureCombat.aggro_target/3`).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @exile 167
  @dominion 166

  # Spawn ids repeat within a world's data: the creature id picks the one.
  defp spawned(world, creature_id, spawn_id) do
    {:ok, zone} = Store.get_creature_spawns(world)

    spawn_def =
      Enum.find(zone.creature_spawns, &(&1.id == spawn_id and &1.creature_id == creature_id))

    assert spawn_def, "no captured spawn #{spawn_id} in world #{world}"
    {1, cs} = Creatures.load_spawns(Creatures.new(world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  defp aggro(c, faction, level) do
    {x, y, z} = c.entity.position

    player = %{
      alive?: true,
      position: {x + 3.0, y, z},
      hit_radius: 0.5,
      level: level,
      faction: faction
    }

    CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position)
  end

  defp facts(c) do
    c = CreatureCombat.with_aggro_scan(c)
    unit = Unit.from_creature(c)

    %{
      facts: Map.delete(c.aggro_scan, :key),
      combatant?: CreatureCombat.combatant?(c),
      level: unit.level,
      faction: unit.faction,
      attackable?: Unit.attackable?(unit),
      script_flags: Map.get(c, :script_flags),
      spawn_def: Map.drop(c.spawn_def, [:stat_overrides])
    }
  end

  test "Fool's Hope SatCom Tech (Wilderrun, an Exile unit) attacks a level 31 Dominion player" do
    c = spawned(22, 48_921, 4271)
    assert c.entity.creature_id == 48_921
    assert Faction.disposition(Unit.from_creature(c).faction, @dominion) == :hostile

    assert aggro(c, @dominion, 31) == 1, "no aggro: #{inspect(facts(c))}"
    assert aggro(c, @exile, 31) == nil
  end

  test "a Venombite Spider (Crimson Isle) is of Spider Neutral (538), neutral towards players by its own row" do
    c = spawned(870, 24_057, 234)
    assert c.entity.creature_id == 24_057
    faction = Unit.from_creature(c).faction
    assert faction == 538
    assert Faction.disposition(faction, @dominion) == :neutral
    assert aggro(c, @dominion, 3) == nil
  end

  test "the Eldan Construct at Exo-Site N22 (level 11) attacks a player of its level, not one 5 levels above" do
    c = spawned(51, 32_684, 2717)
    assert c.entity.creature_id == 32_684
    assert Faction.disposition(Unit.from_creature(c).faction, @exile) == :hostile

    assert aggro(c, @exile, 11) == 1, "no aggro: #{inspect(facts(c))}"
    assert aggro(c, @exile, 16) == nil
  end
end
