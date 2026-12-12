defmodule BezgelorWorld.Zone.AggroOverrideCostTest do
  @moduledoc """
  A player under a ReputationModify aura carries `:reputation_overrides`, and the idle aggro scan asks of every
  creature near it whether the override leaves that creature at peace. The question needs the creature's faction
  alone, and only of a creature in range: building the whole spell unit for it (every property of its level),
  for thousands of creatures and mostly for ones far out of range, is the whole of a slow tick.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  import BezgelorWorld.Test.CallCount

  defp creature(position) do
    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: 2,
        faction: 281,
        level: 11,
        position: position,
        health: 1000,
        max_health: 1000
      },
      ai: AI.new(position, wander_enabled: false),
      spawn_def: %{faction1: 281, faction2: 281, entity_type: 0}
    }
  end

  defp player(position) do
    %{
      position: position,
      hit_radius: 1.0,
      faction: 167,
      level: 11,
      alive?: true,
      connection: nil,
      world_id: nil,
      reputation_overrides: %{281 => 32_000}
    }
  end

  test "no unit is built for a creature out of range of a player with an override" do
    c = creature({0.0, 0.0, 0.0})
    players = %{10 => player({200.0, 0.0, 0.0})}

    {answer, built} =
      calls({Unit, :from_creature, 1}, fn ->
        CreatureCombat.aggro_target(c, players, c.entity.position)
      end)

    assert answer == nil
    assert built == 0
  end

  test "nor for one in range" do
    c = creature({0.0, 0.0, 0.0})
    players = %{10 => player({3.0, 0.0, 0.0})}

    {_answer, built} =
      calls({Unit, :from_creature, 1}, fn ->
        CreatureCombat.aggro_target(c, players, c.entity.position)
      end)

    assert built == 0
  end

  # The rule as it read the whole unit's faction before.
  defp at_peace_by_unit?(c, player) do
    faction = Unit.from_creature(c).faction
    overrides = player.reputation_overrides

    Faction.client_level(player.faction, faction, overrides) !=
      Faction.client_level(player.faction, faction, %{}) and
      Faction.client_disposition(player.faction, faction, overrides) != :hostile
  end

  @tag timeout: 300_000
  test "the same decisions as by the whole unit's faction, over world 51's creatures" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(51))
    sample = cs.creatures |> Enum.sort() |> Enum.take_every(7) |> Enum.map(&elem(&1, 1))

    results =
      for c <- sample,
          {x, y, z} = at = c.entity.position,
          faction = Unit.from_creature(c).faction,
          amount <- [32_000, -32_000],
          player_faction <- [166, 167],
          dx <- [3.0, 40.0] do
        player = %{
          player({x + dx, y, z})
          | faction: player_faction,
            reputation_overrides: %{faction => amount}
        }

        peaceful? = at_peace_by_unit?(c, player)

        expected =
          if peaceful?,
            do: nil,
            else:
              CreatureCombat.aggro_target(
                c,
                %{10 => Map.delete(player, :reputation_overrides)},
                at
              )

        assert CreatureCombat.aggro_target(c, %{10 => player}, at) == expected
        {peaceful?, expected}
      end

    # Both answers of both questions were met.
    assert Enum.any?(results, &match?({true, _}, &1))
    assert Enum.any?(results, &match?({false, 10}, &1))
    assert Enum.any?(results, &match?({false, nil}, &1))
  end
end
