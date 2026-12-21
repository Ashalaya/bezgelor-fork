defmodule BezgelorWorld.Zone.SparringZoneTest do
  @moduledoc """
  The Landing Site's staged fights, end to end in the Northern Wilds (`Zone.Sparring`): the Yeti
  Snowstalkers made for the scene (Creature2 51126) are paired with the Crash Survivors they
  face, and a player standing by sees them trade blows (spell start, go and finish) without
  either losing health.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @world 426
  @yeti 51_126
  @survivors [11_172, 11_173]

  @watcher EntityId.player(73)
  # Level 50: the level 3 yetis don't aggro on it (the aggro range shrinks with the level gap).
  @character %{id: 73, name: "Watcher", race: 1, sex: 0, class: 1, level: 50, faction_id: 166}

  setup do
    Application.put_env(:bezgelor_world, :sparring, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :sparring, false) end)

    # The fighters are marked when the zone loads (`Sparring.mark/1`): a Northern Wilds another test left
    # running loaded with sparring off, so this test starts its own.
    InstanceSupervisor.stop_instance(@world, 1)

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Northern Wilds"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
    {:ok, zone: {@world, 1}}
  end

  test "the Survivor yetis spar with the survivors they face, and nobody gets hurt", %{zone: zone} do
    creatures = wait_for_creatures(zone)

    pairs =
      for c <- Creatures.list(creatures),
          c.entity.creature_id == @yeti,
          partner = Map.get(c, :spar_partner),
          partner != nil,
          do: {c, Map.fetch!(creatures.creatures, partner)}

    assert length(pairs) >= 20
    assert Enum.all?(pairs, fn {_yeti, partner} -> partner.entity.creature_id in @survivors end)

    {yeti, survivor} = hd(pairs)
    {x, y, z} = yeti.entity.position
    conn = enter(zone, {x + 10.0, y, z}, self())
    # The connection's creature view registers what it is shown (as creature_combat_test does).
    BezgelorWorld.CreatureViewers.add(yeti.entity.guid, conn)
    BezgelorWorld.CreatureViewers.add(survivor.entity.guid, conn)

    assert_receive {:sent, :server_spell_start, _}, 8_000
    assert_receive {:sent, :server_spell_go, _}, 2_000
    assert_receive {:sent, :server_spell_finish, _}, 3_000

    # Only the animation: both at full health, neither in combat.
    creatures = creatures(zone)

    for guid <- [yeti.entity.guid, survivor.entity.guid] do
      c = Map.fetch!(creatures.creatures, guid)
      assert c.entity.health == c.entity.max_health
      refute c.ai.state == :combat
      refute AI.dead?(c.ai)
    end
  end

  defp enter(zone, position, test) do
    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: @watcher,
      type: :player,
      name: "Watcher",
      level: 50,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 10_000,
      max_health: 10_000
    }

    :ok = Instance.enter(zone, player, @character, conn)
    conn
  end

  defp creatures({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures

  defp wait_for_creatures(zone) do
    deadline = System.monotonic_time(:millisecond) + 20_000
    do_wait_for_creatures(zone, deadline)
  end

  # A zone that still loads answers nothing (it reads its spawns first): that is a "not yet", not a failure.
  defp do_wait_for_creatures(zone, deadline) do
    creatures =
      try do
        creatures(zone)
      catch
        :exit, {:timeout, _} -> %Creatures{}
      end

    cond do
      Enum.any?(Creatures.list(creatures), &Map.has_key?(&1, :spar_partner)) ->
        creatures

      System.monotonic_time(:millisecond) > deadline ->
        flunk("no staged fighters were marked")

      true ->
        Process.sleep(50)
        do_wait_for_creatures(zone, deadline)
    end
  end
end
