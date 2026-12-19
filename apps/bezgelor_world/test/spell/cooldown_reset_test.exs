defmodule BezgelorWorld.Spell.CooldownResetTest do
  @moduledoc """
  CooldownReset (Spell4Effects effectType 108) had no handler: Protogames Academy's "IA Cycle - Reset
  Cooldowns" (76329), which every Shield and Destroy of the first room's bosses proxies on the group,
  left the players' cooldowns running. A row with no data now ends every running cooldown of the unit
  it lands on; the two rows with data are not read.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @academy_reset 76_329
  # "[UP] Critter - Cooldown Reset": a row with data (dataBits00 16, dataBits01 72379, ...)
  @critter_reset 72_378

  defp player(guid),
    do: %{
      guid: guid,
      type: :player,
      entity_type: 20,
      health: 100,
      max_health: 100,
      faction: 166,
      alive?: true
    }

  defp boss(guid),
    do: %{
      guid: guid,
      type: :creature,
      entity_type: 2,
      health: 100,
      max_health: 100,
      faction: 1322,
      alive?: true
    }

  defp run(spell4_id, caster, targets) do
    {:ok, spell4} = Store.get(:spells, spell4_id)

    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.filter(&(Map.get(&1, :effectType) == 108))
    |> Enum.reduce(
      {targets, [], []},
      &Caster.run_effect(&1, spell4, caster, &2, %{effect_id: fn -> 1 end}, %{})
    )
  end

  test "the Academy's reset lands on each player its area takes as an end of all their cooldowns, listed for the client" do
    caster = boss(1)

    targets = [
      %{flags: 1, unit: caster, effects: []},
      %{flags: 4, unit: player(2), effects: []},
      %{flags: 4, unit: player(3), effects: []}
    ]

    {targets, actions, _} = run(@academy_reset, caster, targets)

    assert [{:modify_cooldown_of, 2, -1, 0, 3, +0.0}, {:modify_cooldown_of, 3, -1, 0, 3, +0.0}] =
             actions

    assert [_] = Enum.at(targets, 1).effects
    assert [] = Enum.at(targets, 0).effects, "the row is for the area's units, not the caster"
  end

  test "every running cooldown ends, whatever spell it is, and the client is told each" do
    now = 100_000

    player = %{
      Caster.new()
      | cooldowns: %{19_190 => now + 30_000, 23_276 => now + 120_000, 1 => now - 10}
    }

    {player, packets} = Caster.modify_cooldown(player, {-1, 0, 3, 0.0}, now)
    assert player.cooldowns == %{1 => now - 10}
    assert length(packets) == 2
  end

  test "a row with data is not read" do
    caster = player(1)
    {_targets, actions, _} = run(@critter_reset, caster, [%{flags: 1, unit: caster, effects: []}])
    assert actions == []
  end
end
