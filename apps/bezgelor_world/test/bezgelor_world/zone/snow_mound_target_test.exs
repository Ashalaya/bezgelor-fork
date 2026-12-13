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

  alias BezgelorWorld.Zone.InstanceHooks

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_world, :snow_mound_target) end)
    :ok
  end

  test "world 51 sends Avanti's Snow Mound (25165) as entity type 0, and nothing else changes" do
    assert InstanceHooks.entity_types(51) == %{25_165 => 0}
    assert InstanceHooks.entity_types(3460) == %{73_494 => 0}
    assert InstanceHooks.entity_types(22) == %{}
  end

  test "the switch snow_mound_target: false keeps the captured Simple entity" do
    Application.put_env(:bezgelor_world, :snow_mound_target, false)

    assert InstanceHooks.entity_types(51) == %{}
    assert InstanceHooks.entity_types(3460) == %{73_494 => 0}
  end
end
