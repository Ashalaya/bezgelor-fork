defmodule BezgelorWorld.Zone.WeaponsLockerTest do
  @moduledoc """
  GitHub #984: the Weapons Lockbox (Creature2 52716, "LB0001 - PathSoldier - Default Locker- Soldier Unlock") did
  nothing when used, in Everstar Grove, Celestion, Auroria, Northern Wilds, Crimson Isle and Algoroc.

  Its activate spell is 55640 "WL- PathSoldier ACBAR - Weapon Locker - Action Bar" (2 s cast, 5 m). Spell4Effects
  132773 is an ActionBarSet (23) of ActionBarShortcutSet 474 (flag 0x2, until removed): the five buttons 55643 Atom
  Neutralizer Gun, 60906 Frag Grenade, 60907 Stun Grenade, 60909 Aegis 4 Defense System and 55644 Remove Action bar.
  132774 is the Activate (7) on the locker. Using the locker shows that bar.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.Instance

  @locker 52_716
  @locker_spell 55_640
  @bar_set 474
  # Celestion, Cursewood (report 824 stood here; world 51).
  @at {1299.5, -904.1, -1866.0}
  @locker_at {1301.0, -904.1, -1866.0}

  defp start do
    zone = start_zone(world_id: 963_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        position: @at,
        character: [level: 8, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp spawn_locker(zone) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @locker_at)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{
          c.entity
          | creature_id: @locker,
            health: 100,
            position: @locker_at,
            level: 1
        })
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  test "using the weapons locker shows the soldier weapons bar" do
    {zone, guid} = start()
    locker = spawn_locker(zone)

    # ClientActivateUnitCast; 55640 has a 2 s cast.
    Instance.activate_unit(zone, guid, locker, :cast, 1)
    packets = collect_packets(3_000)

    assert eventually(fn -> @locker_spell in auras(zone, guid) end, 2_000),
           "the locker's bar aura (55640) on the player: #{inspect(auras(zone, guid))}"

    assert Enum.any?(packets, fn {op, _} -> op == :server_show_action_bar end),
           "ServerShowActionBar for set #{@bar_set}: #{inspect(Enum.map(packets, &elem(&1, 0)))}"

    # The bar's first button (ClientGameCommand, ShortcutSet 0, index 0) casts 55643 "Give Item - Atom Neutralizer
    # Gun" (GiveItemToPlayer 37259).
    assert Instance.bar_button(zone, guid, %{
             set: 7,
             index: 0,
             target: 0,
             position: nil,
             client_cast_id: 2
           }) == :cast

    await_spell_start(55_643)
  end

  # The placed lockers of the reports, in their own zones (Creature2 52716 spawns), used the way the client uses
  # them (ClientActivateUnitCast from 2 to 3 m away). Crimson Isle (870, reports 953, 2041), Northern Wilds (426,
  # reports 658, 1345), Celestion and Algoroc (51, reports 383, 824, 1295), Auroria (22, report 621) and Everstar
  # Grove (990, report 289).
  for {world, faction, locker_at, at} <- [
        {870, 167, {-7710.793, -940.0007, -652.7197}, {-7708.9, -940.5, -652.6}},
        {426, 166, {3995.091, -709.433, -5360.694}, {3995.5, -710.1, -5358.1}},
        {51, 166, {1303.772, -903.8019, -1863.165}, {1301.1, -904.0, -1863.5}},
        {22, 167, {-1208.481, -887.2939, -1003.514}, {-1206.0, -887.5, -1005.0}},
        {990, 166, {-577.8582, -905.4689, -3299.852}, {-576.7, -905.5, -3297.1}}
      ] do
    @world world
    @faction faction
    @placed locker_at
    @stand at
    test "the placed locker in world #{world} shows the bar to a player standing at it" do
      zone =
        start_zone(world_id: @world, instance_id: 964_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          position: @stand,
          character: [level: 8, faction_id: @faction],
          health: 10_000
        )

      Instance.player_moved(zone, guid, @stand, nil)
      collect_packets_for(500)

      assert [%{entity: %{guid: locker}} | _] = creatures_of(zone, @locker, @placed, 3.0)

      Instance.activate_unit(zone, guid, locker, :cast, 1)
      # Up to a deadline, not until it is quiet: creatures that walk about near the player never are.
      packets = collect_packets_for(3_000)

      assert eventually(fn -> @locker_spell in auras(zone, guid) end, 2_000),
             "the locker's bar aura (55640) on the player: #{inspect(auras(zone, guid))}; " <>
               inspect(Enum.map(packets, &elem(&1, 0)))

      # The aura is there, so the bar has been sent, perhaps after the deadline.
      assert Enum.any?(packets ++ collect_packets_for(200), fn {op, _} -> op == :server_show_action_bar end)
    end
  end
end
