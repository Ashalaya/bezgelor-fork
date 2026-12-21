defmodule BezgelorWorld.LiveEvents.MallShieldTest do
  @moduledoc """
  A player with a gear shield keeps it in the SuperMall (`BezgelorWorld.LevelScaling`). The boost
  scales the shield's capacity (ShieldCapacityMax, 41) with its item's power, as it scales the other
  gear, and leaves its absorb share (ShieldMitigationMax, 175) as it is. The shield is a real level
  15's own shield (item 12691, quest tier: 3,375 outside the mall) and is 11,250 inside, below the
  14,850 of the real 50's shield (item 52810).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.DataCase
  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @mall 3094
  @entry 47_085
  @class 1
  @shield 12_691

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

  defp character! do
    {_account, character} = DataCase.account_with_character(%{level: 15, total_xp: 0})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    character
  end

  defp gear, do: Kit.gear(@class, 15, :quest) ++ [%{item_id: @shield, slot: 15}]

  # The zone's own record of the player (the shield is kept there, not on the entity).
  defp info(zone, guid) do
    {world_id, instance_id} = zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    :sys.get_state(pid).player_info[guid]
  end

  defp enter_shielded(zone, character) do
    enter(zone, connection(),
      id: character.id,
      position: wl(@entry),
      health: 1000,
      character: [level: 15, class: @class, equipped: gear()]
    )
  end

  test "a real level 15 with its shield enters the mall with the boosted shield, full, its share unchanged" do
    zone = zone(4_661)
    character = character!()
    player = enter_shielded(zone, character)

    outside =
      PlayerProperties.for_character(%{level: 15, class: @class, equipped: gear()}, gear(), nil)

    boosted =
      PlayerProperties.for_character(%{level: 15, class: @class, equipped: gear()}, gear(), 50)

    i = info(zone, player)

    assert PlayerResources.shield_max(i) == trunc(boosted[41])

    assert PlayerResources.shield(i) == PlayerResources.shield_max(i),
           "the shield did not enter full"

    assert PlayerResources.shield_max(i) > trunc(outside[41]),
           "the boost did not raise the shield"

    assert PlayerResources.shield_max(i) < 14_850,
           "the boosted shield is not below the real 50's 52810 (14,850)"

    assert Map.get(i.properties, 175) == Map.get(outside, 175),
           "the absorb share changed in the mall"
  end

  test "the shield keeps its percentage when the player dies in the mall, and is full again after the wake",
       %{} do
    zone = zone(4_662)
    character = character!()
    player = enter_shielded(zone, character)
    max = PlayerResources.shield_max(info(zone, player))

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)

    assert PlayerResources.shield_max(info(zone, player)) < max,
           "the dead player's shield maximum is still the boosted one"

    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    revived = info(zone, player)
    assert PlayerResources.shield_max(revived) == max
    assert PlayerResources.shield(revived) == max
  end
end
