defmodule BezgelorWorld.Zone.HoverboardSprintZoneTest do
  @moduledoc """
  The hoverboard flame trail in a zone instance (`:hoverboard_trail`): the
  board moves and costs what it did without it, in every movement mode, in and
  out of combat, with and without the sprint key; Hoverboard Sprint Visual
  82298 appears while the rider moves where the client sprints.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Duels, Instance, InstanceSupervisor}

  # [PMOUNT] Summon Spell - Hoverboard - Flux (UnitVehicle 411, type 4); the ground Equivar.
  @flux 38_544
  @equivar 2823
  @guid EntityId.player(93)
  @pos {1000.0, 10.0, 1000.0}
  @trail 82_298
  # Extra Gas: a speed pad's boost, MountSpeedMultiplier x1.5 for 1 s.
  @pad_boost 85_424
  @walk 0
  @run 1
  @sprint 2

  setup do
    default = Application.get_env(:bezgelor_world, :hoverboard_trail)
    Application.put_env(:bezgelor_world, :hoverboard_trail, true)
    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, _pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)

      if default == nil,
        do: Application.delete_env(:bezgelor_world, :hoverboard_trail),
        else: Application.put_env(:bezgelor_world, :hoverboard_trail, default)
    end)

    {:ok, zone: {world_id, 1}, default: default}
  end

  # A fake connection that reports the speeds the movement check is told.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:speed_property, property, value} -> send(test, {:speed, property, value})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone) do
    player = %Entity{
      guid: @guid,
      type: :player,
      name: "Rider",
      level: 14,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{id: 93, name: "Rider", race: 1, sex: 0, class: 1, level: 14, faction_id: 167}
    :ok = Instance.enter(zone, player, character, connection())
  end

  defp state_of(zone), do: Instance.spell_state(zone, @guid)
  defp auras(zone), do: MapSet.new(state_of(zone).auras, & &1.spell4_id)
  defp has?(zone, spell4_id), do: spell4_id in auras(zone)

  defp eventually(check, left \\ 5_000) do
    cond do
      check.() ->
        true

      left <= 0 ->
        false

      true ->
        Process.sleep(50)
        eventually(check, left - 50)
    end
  end

  # The value of `property` the connection was last told (1.0 if never).
  defp speed(property) do
    receive do
      {:speed, ^property, value} ->
        Process.put({:speed, property}, value)
        speed(property)
    after
      50 -> Process.get({:speed, property}, 1.0)
    end
  end

  defp mount(zone, spell4_id) do
    enter(zone)
    Instance.cast_spell(zone, @guid, %{spell4_id: spell4_id})
    # 52539, the riding skill, lands with every mount.
    assert eventually(fn -> has?(zone, 52_539) end)
  end

  # Ride for `ms`, a movement update every 100 ms.
  defp ride(zone, ms \\ 600) do
    {x, y, z} = @pos

    for _ <- 1..div(ms, 100) do
      step = Process.get(:step, 0) + 1
      Process.put(:step, step)
      Instance.player_moved(zone, @guid, {x + rem(step, 40) * 2.0, y, z}, nil)
      Process.sleep(100)
    end
  end

  # Combat without a hit, which would dismount: an active duel.
  defp combat(zone, fighting?) do
    {world_id, instance_id} = zone
    duels = if fighting?, do: %{1 => %{phase: :active, challenger: @guid, opponent: 0}}, else: %{}

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn s ->
      %{s | duels: %{(Map.get(s, :duels) || Duels.new()) | duels: duels}}
    end)

    assert eventually(fn ->
             state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
             MapSet.member?(state.players_in_combat, @guid) == fighting?
           end)
  end

  # Speed and cost in each mode, in and out of combat, with and without the key.
  defp every_case(zone) do
    for fighting? <- [false, true], mode <- [@walk, @run, @sprint], key? <- [false, true] do
      combat(zone, fighting?)
      Instance.mobility(zone, @guid, {:move_speed, mode})
      if key?, do: Instance.mobility(zone, @guid, {:sprint, true})
      ride(zone, 400)

      seen = %{
        case: {fighting?, mode, key?},
        mount_speed: speed(191),
        move_speed: speed(100),
        endurance: state_of(zone).vitals[5],
        sprints: Enum.filter([1316, 80_529, 56_621, 80_531, 80_530], &has?(zone, &1))
      }

      Instance.mobility(zone, @guid, {:sprint, false})
      ride(zone, 200)
      {seen, speed(191), speed(100)}
    end
  end

  test "speed and Endurance are unchanged in all twelve cases, and after the key is let go", %{zone: zone} do
    mount(zone, @flux)

    for {seen, after_mount, after_move} <- every_case(zone) do
      assert %{mount_speed: 1.5, move_speed: 1.0, endurance: 500.0, sprints: [80_530]} = seen, inspect(seen)
      assert {after_mount, after_move} == {1.5, 1.0}, inspect(seen)
    end
  end

  test "the switch is on by default", %{default: default} do
    assert default == true
  end

  test "Sprint mode: a trail while moving, none standing, back on the next ride", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    refute has?(zone, @trail)

    ride(zone)
    assert has?(zone, @trail)
    assert eventually(fn -> not has?(zone, @trail) end, 3_000)

    ride(zone)
    assert has?(zone, @trail)
  end

  test "Run mode: a trail only while the sprint key is held", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @run})
    ride(zone)
    refute has?(zone, @trail)

    Instance.mobility(zone, @guid, {:sprint, true})
    ride(zone)
    assert has?(zone, @trail)

    Instance.mobility(zone, @guid, {:sprint, false})
    ride(zone, 300)
    refute has?(zone, @trail)
  end

  test "in combat: no trail from Sprint mode, one from the key", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    ride(zone)
    assert has?(zone, @trail)

    combat(zone, true)
    ride(zone)
    refute has?(zone, @trail)

    Instance.mobility(zone, @guid, {:sprint, true})
    ride(zone)
    assert has?(zone, @trail)

    Instance.mobility(zone, @guid, {:sprint, false})
    ride(zone, 300)
    refute has?(zone, @trail)

    combat(zone, false)
    ride(zone)
    assert has?(zone, @trail)
  end

  test "a key pressed before the fight does not trail into it", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @run})
    Instance.mobility(zone, @guid, {:sprint, true})
    ride(zone)
    assert has?(zone, @trail)

    combat(zone, true)
    ride(zone)
    refute has?(zone, @trail)
  end

  test "a speed pad's boost applies as before while the trail runs", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    ride(zone)
    assert speed(191) == 1.5

    Instance.cast_spell(zone, @guid, %{spell4_id: @pad_boost, target_id: @guid, user_initiated: false})
    assert_receive {:speed, 191, 2.25}, 2_000
    assert has?(zone, 80_530)
    assert eventually(fn -> not has?(zone, @pad_boost) end, 4_000)
    assert speed(191) == 1.5
  end

  test "dismounting leaves no trail, and the key does not carry to the next ride", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @run})
    Instance.mobility(zone, @guid, {:sprint, true})
    ride(zone)
    assert has?(zone, @trail)

    Instance.dismount(zone, @guid)
    assert eventually(fn -> not has?(zone, 52_539) end)
    refute has?(zone, @trail)
    refute Map.has_key?(state_of(zone).mobility, :board_key)
  end

  test "a ground mount has no trail", %{zone: zone} do
    mount(zone, @equivar)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    Instance.mobility(zone, @guid, {:sprint, true})
    ride(zone)
    refute has?(zone, @trail)
    assert has?(zone, 80_530)
  end

  test "with the switch off there is no trail", %{zone: zone} do
    Application.put_env(:bezgelor_world, :hoverboard_trail, false)
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    ride(zone)
    refute has?(zone, @trail)
  end
end
