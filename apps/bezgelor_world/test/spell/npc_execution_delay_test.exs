defmodule BezgelorWorld.Spell.NpcExecutionDelayTest do
  @moduledoc """
  NpcExecutionDelay (Spell4Effects type 35) is how long, from the start of its cast, a
  creature waits before acting again (`CastMethod.stand_ms/1`, designed): King Plush's
  Blocking holds him for the block, and a creature's cast keeps its own timing.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{CastMethod, Caster}
  alias BezgelorWorld.Zone.CreatureAbilityRotation

  # King Plush's Blocking: a 1 s cast of a 15 s block (its last proxy 15 s in), NpcExecutionDelay 15.5 s.
  @blocking 82_453
  # Dreamspore's Veggie Dash: instant, NpcExecutionDelay 1.5 s.
  @veggie_dash 80_088
  # Skug's Charged Melee Attack: a 3 s cast, NpcExecutionDelay 3 s.
  @charged_attack 4109

  @unit %{
    guid: 0x4000_0100,
    type: :creature,
    entity_type: 0,
    position: {0.0, 0.0, 0.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 3.0,
    faction: 1264,
    level: 50,
    health: 1_000_000,
    max_health: 1_000_000,
    shield: 0,
    max_shield: 0,
    properties: %{},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  defp spell(id), do: elem(Store.get(:spells, id), 1)

  # When the first execution is scheduled, ms after the cast starts.
  defp first_execution(unit, id) do
    {_caster, actions} = Caster.cast(Caster.new(), %{spell4_id: id, user_initiated: false}, unit, 0)
    [ms | _] = for {:schedule, ms, _cast_id} <- actions, do: ms
    ms
  end

  test "the longest NpcExecutionDelay of a spell, 0 without one" do
    assert CastMethod.npc_execution_delay(spell(@blocking)) == 15_500
    assert CastMethod.npc_execution_delay(spell(@veggie_dash)) == 1500
    assert CastMethod.npc_execution_delay(%{id: 0}) == 0
  end

  test "a creature stands for the longer of its cast bar and its delay" do
    assert CastMethod.stand_ms(spell(@blocking)) == 15_500
    assert CastMethod.stand_ms(spell(@veggie_dash)) == 1500
    assert CastMethod.stand_ms(spell(@charged_attack)) == 3000
    assert CreatureAbilityRotation.ability(spell(@blocking)).stand_ms == 15_500
  end

  test "the cast keeps its timing: the delay holds the caster, not the execution" do
    player = %{@unit | type: :player, entity_type: 20}
    assert first_execution(@unit, @blocking) == first_execution(player, @blocking)
    assert first_execution(@unit, @veggie_dash) == first_execution(player, @veggie_dash)
  end
end
