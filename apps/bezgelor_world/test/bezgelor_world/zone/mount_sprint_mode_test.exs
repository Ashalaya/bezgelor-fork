defmodule BezgelorWorld.Zone.MountSprintModeZoneTest do
  @moduledoc """
  A ground mount's sprint follows the movement mode, as the sprint does on foot (#1560): the
  client's mount sprint is GameFormula 1227's column 3, Mount Sprint - Tier 2 80530, and it is
  started like the foot sprint (always in Sprint mode out of combat, on the key in Run mode). It
  was cast with every mount, so the Run mode (sprint on request) ran at the sprint speed.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # [PMOUNT] Summon Spell - Hoverboard - Flux (UnitVehicle 411, type 4); the ground Equivar.
  @flux 38_544
  @mount_sprint 80_530
  @equivar 2823
  @guid EntityId.player(93)
  @pos {1000.0, 10.0, 1000.0}
  @run 1
  @sprint 2

  setup do
    default = Application.get_env(:bezgelor_world, :mount_sprint_follows_mode)
    Application.delete_env(:bezgelor_world, :mount_sprint_follows_mode)
    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, _pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)

      if default == nil,
        do: Application.delete_env(:bezgelor_world, :mount_sprint_follows_mode),
        else: Application.put_env(:bezgelor_world, :mount_sprint_follows_mode, default)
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

  test "Run mode: the mount runs at its normal speed, and sprints on the key", %{zone: zone} do
    mount(zone, @equivar)
    Instance.mobility(zone, @guid, {:move_speed, @run})
    ride(zone)
    refute has?(zone, @mount_sprint)
    assert speed(191) == 1.0

    Instance.mobility(zone, @guid, {:sprint, true})
    assert eventually(fn -> has?(zone, @mount_sprint) end)
    ride(zone)
    assert speed(191) == 1.5

    Instance.mobility(zone, @guid, {:sprint, false})
    assert eventually(fn -> not has?(zone, @mount_sprint) end)
    ride(zone)
    assert speed(191) == 1.0
  end

  test "Sprint mode: the mount sprints out of combat, and Run mode stops it", %{zone: zone} do
    mount(zone, @equivar)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    assert eventually(fn -> has?(zone, @mount_sprint) end)
    ride(zone)
    assert speed(191) == 1.5

    Instance.mobility(zone, @guid, {:move_speed, @run})
    assert eventually(fn -> not has?(zone, @mount_sprint) end)
    ride(zone)
    assert speed(191) == 1.0
  end

  test "mounting in Sprint mode sprints at once, and dismounting leaves no mount sprint", %{
    zone: zone
  } do
    enter(zone)
    Instance.mobility(zone, @guid, {:move_speed, @sprint})
    Instance.cast_spell(zone, @guid, %{spell4_id: @equivar})
    assert eventually(fn -> has?(zone, 52_539) and has?(zone, @mount_sprint) end)

    Instance.dismount(zone, @guid)
    assert eventually(fn -> not has?(zone, 52_539) end)
    refute has?(zone, @mount_sprint)
  end

  test "a hoverboard keeps the mount sprint in Run mode, as the board's tests pin", %{zone: zone} do
    mount(zone, @flux)
    Instance.mobility(zone, @guid, {:move_speed, @run})
    ride(zone)
    assert has?(zone, @mount_sprint)
    assert speed(191) == 1.5
  end

  test "with the switch off the mount sprints in every mode, as before", %{zone: zone} do
    Application.put_env(:bezgelor_world, :mount_sprint_follows_mode, false)
    mount(zone, @equivar)
    Instance.mobility(zone, @guid, {:move_speed, @run})
    ride(zone)
    assert has?(zone, @mount_sprint)
    assert speed(191) == 1.5
  end
end
