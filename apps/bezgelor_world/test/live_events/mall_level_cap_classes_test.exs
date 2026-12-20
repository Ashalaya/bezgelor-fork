defmodule BezgelorWorld.LiveEvents.MallLevelCapClassesTest do
  @moduledoc """
  Cap condition 4 for two more classes: enter and leave in the zone, for a Warrior (class 1, whose
  boosted health is under its reference, so the cap does not bite) and a Medic (class 4, whose
  boosted health is capped at 27,850). The Esper test in `mall_level_cap_zone_test.exs` covers the
  death and relog; the code path is the same for every class (`PlayerProperties.for_character/3`
  reads the class's reference from `LevelScaling.boost_cap/2`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.DataCase
  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @entry 47_085

  defp zone(instance_id) do
    start_zone(
      world_id: @mall,
      instance_id: instance_id,
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp character!(class) do
    {_account, character} = DataCase.account_with_character(%{level: 10, total_xp: 1_000})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {character, class}
  end

  # The boosted maximum health (uncapped) and the real level 10 maximum, with this class's quest gear.
  defp uncapped_boosted(class, gear) do
    PlayerProperties.for_character(%{level: 10, class: class, equipped: gear}, gear, 50)
    |> PlayerProperties.max_health()
  end

  defp own_max(class, gear) do
    PlayerProperties.for_character(%{level: 10, class: class, equipped: gear}, gear, nil)
    |> PlayerProperties.max_health()
  end

  defp enter_class(zone, character, class, gear) do
    enter(zone, connection(),
      id: character.id,
      position: wl(@entry),
      health: 1000,
      character: [level: 10, class: class, equipped: gear]
    )
  end

  test "a Warrior: entering is at full health at most the reference, and leaving keeps the fraction" do
    class = 1
    gear = Kit.gear(class, 10, :quest)
    zone = zone(4_651)
    {character, _} = character!(class)
    player = enter_class(zone, character, class, gear)

    {:ok, entity} = Instance.get_entity(zone, player)
    assert entity.max_health == min(uncapped_boosted(class, gear), 31_675)
    assert entity.health == entity.max_health

    assert {:ok, left} = Instance.leave(zone, player)
    assert left.health == left.max_health
    assert :error = Instance.get_entity(zone, player)
  end

  test "a Medic: entering is capped at the real 50 reference (27,850), and leaving keeps the fraction" do
    class = 4
    gear = Kit.gear(class, 10, :quest)
    zone = zone(4_652)
    {character, _} = character!(class)
    player = enter_class(zone, character, class, gear)

    {:ok, entity} = Instance.get_entity(zone, player)
    assert uncapped_boosted(class, gear) > 27_850, "the Medic's boost is not above the reference"
    assert entity.max_health == 27_850
    assert entity.health == entity.max_health
    assert entity.max_health > own_max(class, gear)

    assert {:ok, left} = Instance.leave(zone, player)
    assert left.health == left.max_health
    assert :error = Instance.get_entity(zone, player)
  end
end
