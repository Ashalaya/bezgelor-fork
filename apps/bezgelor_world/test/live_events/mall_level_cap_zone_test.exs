defmodule BezgelorWorld.LiveEvents.MallLevelCapZoneTest do
  @moduledoc """
  The cap on a boosted player's health and ratings in the zone (`PlayerProperties` cap, see
  `mall_level_cap_test.exs` for the pure rule), at the points where a player's state changes: enter,
  leave, death and a relog. Each test uses a level 10 Esper with quest gear, whose boosted maximum
  health is capped at the real 50 reference (27,820) against its own 28,000.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.Characters
  alias BezgelorDb.DataCase
  alias BezgelorDb.WriteBehind
  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @entry 47_085
  @class 3
  @gear Kit.gear(@class, 10, :quest)

  # Created in the test, after its zone has started: the sandbox checkout happens in start_zone, so
  # a character made in a setup block is out of the test process's ownership.
  defp character! do
    {_account, character} = DataCase.account_with_character(%{level: 10, total_xp: 1_000})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    character
  end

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

  defp enter_player(zone, character) do
    enter(zone, connection(),
      id: character.id,
      position: wl(@entry),
      health: 1000,
      character: [level: 10, class: @class, equipped: @gear]
    )
  end

  # The maximum health a real level 10 with this gear has, and a real level 50 with it (the cap's
  # reference): the unboosted and the boosted values of the zone, nothing else.
  defp own_max do
    PlayerProperties.for_character(%{level: 10, class: @class, equipped: @gear}, @gear, nil)
    |> PlayerProperties.max_health()
  end

  defp boosted_max do
    PlayerProperties.for_character(%{level: 10, class: @class, equipped: @gear}, @gear, 50)
    |> PlayerProperties.max_health()
  end

  test "entering boosted: the maximum is the capped value and the player enters at full health" do
    zone = zone(4_631)
    character = character!()
    player = enter_player(zone, character)

    {:ok, entity} = Instance.get_entity(zone, player)

    assert entity.max_health == 27_820,
           "boosted max health #{entity.max_health}, not the real 50 reference 27820 (uncapped #{boosted_max()})"

    assert entity.health == entity.max_health,
           "entered at #{entity.health} of #{entity.max_health}"
  end

  # The reply of `leave` is the player as it leaves (still boosted): what it keeps is its health
  # fraction, and the zone drops it, so nothing boosted stays in the zone.
  test "leaving: the health is full at its percentage and the zone drops the player" do
    zone = zone(4_632)
    character = character!()
    player = enter_player(zone, character)
    assert {:ok, entity} = Instance.leave(zone, player)

    assert entity.health == entity.max_health, "left at #{entity.health} of #{entity.max_health}"
    assert :error = Instance.get_entity(zone, player)
  end

  test "dying ends the boost: the maximum is the real one and the player is at zero health" do
    zone = zone(4_633)
    character = character!()
    player = enter_player(zone, character)

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    {:ok, entity} = Instance.get_entity(zone, player)

    assert entity.health == 0

    assert entity.max_health == own_max(),
           "dead with max health #{entity.max_health}, not the real level 10 value #{own_max()}"
  end

  test "a relog: the boost is back at the cap and nothing boosted is saved" do
    zone = zone(4_634)
    character = character!()
    player = enter_player(zone, character)
    assert {:ok, _} = Instance.leave(zone, player)

    player = enter_player(zone, character)
    {:ok, entity} = Instance.get_entity(zone, player)
    assert entity.max_health == 27_820

    assert {:ok, _} = Instance.leave(zone, player)

    # The database holds the real level and XP after the boosted session (nothing boosted is written).
    WriteBehind.flush(character.id)
    row = Characters.get_character(character.id)
    assert row.level == 10, "saved level #{row.level} after a boosted session, not 10"
    assert row.total_xp == 1_000
  end
end
