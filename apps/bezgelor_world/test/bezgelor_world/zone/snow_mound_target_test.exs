defmodule BezgelorWorld.Zone.SnowMoundTargetTest do
  @moduledoc """
  Issue #954: A Frosty Request (5588), "Build a Snowlopp on Avanti's Snow Mound" (objective 8393,
  SpellSuccess of Spell4 30858, a unit-target spell). The mound, Creature2 25165 "Lumpy Snow", is
  captured in world 51 as a Simple entity (EntityType 10, CreationTypeEnum 10), which the client
  does not let a player select, so the spell stops at "target required" and is never sent. It is
  sent as entity type 0, as the NPE Sim-Turret is (`InstanceHooks`), behind the switch
  `snow_mound_target`.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorWorld.Zone.{Creatures, InstanceHooks}

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_world, :snow_mound_target) end)
    :ok
  end

  test "world 51 sends Avanti's Snow Mound (25165) as entity type 0, and nothing else changes" do
    assert InstanceHooks.entity_types(51) == %{25_165 => 0}
    assert InstanceHooks.entity_types(3460) == %{73_494 => 0}
    assert InstanceHooks.entity_types(22) == %{}
  end

  test "in world 51 the mound comes with UI flags the client can pick it with (no 0x80)" do
    # The client's mouse pick (filter 0x1403a2290) skips a unit with a Creature2 row when
    # 0x14046c6a0 says so: its state word is not 2 (no AnimState prerequisite), uiFlags has 0x80,
    # and it has none of the path activations. The mound's row is uiFlags 0xAF with no
    # prerequisite and no activation, so without the ServerUnitFlags below it can never be
    # selected, whatever its entity type, and Build Snowlopp stops at "target required".
    {_count, zone} =
      InstanceHooks.load_spawns(%{zone_id: 51, zone_data: %{}, zone_creatures: Creatures.new(51)})

    mound = Enum.find(Map.values(zone.creatures), &(&1.entity.creature_id == 25_165))
    assert mound, "Avanti's Snow Mound is not spawned in world 51"

    {:ok, row} = BezgelorData.Store.get_creature_full(25_165)
    assert (row.uiFlags &&& 0x80) != 0

    packets = BezgelorProtocol.CreatureView.packets_for(mound)

    assert {:server_unit_flags, bin} = List.keyfind(packets, :server_unit_flags, 0),
           "no ServerUnitFlags for the mound"

    <<guid::little-32, flags::little-32, ui_flags::little-32>> = bin
    assert guid == mound.entity.guid
    # The client refuses a cast on a unit whose flag word has bit 0 unless the spell is the unit's
    # own activation, or its cast group holds the unit (0x1403b44b0 returns 0x59, TargetGroup, text
    # "Invalid Target"; the word is stored by 0x1403dede0 at unit + 0x24). Build Snowlopp (Spell4
    # 30858) is neither, and the mound has no activation spell, so the bit goes.
    assert (row.flags &&& 1) != 0
    assert (flags &&& 1) == 0
    assert flags == (row.flags &&& bnot(1))
    assert (ui_flags &&& 0x80) == 0
    assert ui_flags == (row.uiFlags &&& bnot(0x80))
  end

  test "Build Snowlopp's own target (24571) stands beside the mound in world 51" do
    # The client lets Build Snowlopp (Spell4 30858, Spell4Base 17247) be cast only at the units of the base's
    # targetGroupIdCastGroup, TargetGroup 2596, and refuses any other unit as "Invalid Target" (Spell4CastResult 89,
    # 0x1403b44b0 through 0x1403b4a20), whatever its flags. The group holds 24571 ("Spell Target - Personal Spawn",
    # also named Avanti's Snow Mound) and not the mound 25165, so a unit of 24571 has to stand at the mound.
    assert BezgelorData.Paths.target_group_creatures(2596) == [24_571]

    {_count, zone} =
      InstanceHooks.load_spawns(%{zone_id: 51, zone_data: %{}, zone_creatures: Creatures.new(51)})

    creatures = Map.values(zone.creatures)
    mound = Enum.find(creatures, &(&1.entity.creature_id == 25_165))
    target = Enum.find(creatures, &(&1.entity.creature_id == 24_571))
    assert mound, "Avanti's Snow Mound is not spawned in world 51"
    assert target, "Build Snowlopp's target (24571) is not spawned in world 51"

    {mx, my, mz} = mound.entity.position
    {tx, ty, tz} = target.entity.position
    distance = :math.sqrt((mx - tx) ** 2 + (my - ty) ** 2 + (mz - tz) ** 2)
    assert distance <= 5.0, "24571 stands #{distance} m from the mound"
  end

  test "the switch snow_mound_target: false keeps the captured Simple entity" do
    Application.put_env(:bezgelor_world, :snow_mound_target, false)

    assert InstanceHooks.entity_types(51) == %{}
    assert InstanceHooks.entity_types(3460) == %{73_494 => 0}
  end
end
