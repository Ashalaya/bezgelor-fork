defmodule BezgelorWorld.Combat.DangerZoneTest do
  @moduledoc """
  The Medic AMP Danger Zone (EldanAugmentation 648, augment Spell4 58912) in a real zone instance
  (player report 2504). Its tooltip (text 533200): "While within 8m of a foe gain an Empower for 8s.
  Can only be triggered by the same foe every 15s. Empower: Increases Assault Power by 10% of your
  current maximum."

  The client data: 58912 lasts until removed and has one Proxy row (147851, targetFlags 4, a tick
  every 500 ms) that casts "Danger Zone - Cooldown" (Spell4 60920: Fluff on the foe, 15 s) on the
  foes within its AoE constraints (299: 5 foes, 0-8 m), with the target prerequisite 24549 (the foe
  does not carry 60920). "Danger Zone - Buff" (Spell4 60918: UnitPropertyModifier, Assault Power
  x1.1, 8 s, on the caster) is the Empower the tooltip names (effect 147846); no row casts it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @amp 648
  @cooldown 60_920
  @buff 60_918

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # A level 50 Medic with Danger Zone on and a creature `distance` metres in front of it.
  defp medic(ctx, id, distance) do
    player = enter_player(ctx.zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)

    creature =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance), health: 1_000_000, level: 50)

    {:ok, %{spell4IdAugment: augment}} = Amps.get(@amp)
    {world_id, instance} = ctx.zone

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:spec_auras, player, [], [augment]}
    )

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment)) end,
      5_000,
      "Danger Zone's augment spell #{augment} never went on the player"
    )

    {player, creature}
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  defp has?(auras, spell4), do: Enum.any?(Map.values(auras || %{}), &(&1.spell4_id == spell4))

  defp creature_auras(ctx, creature), do: Map.get(creature(ctx.zone, creature), :auras) || %{}

  test "a foe within 8 m gives the Medic the Empower and carries the cooldown", ctx do
    {player, creature} = medic(ctx, 1, 5.0)

    eventually(
      fn -> has?(creature_auras(ctx, creature), @cooldown) end,
      3_000,
      "the foe within 8 m never got Danger Zone's cooldown (60920)"
    )

    eventually(
      fn -> has?(auras(ctx, player), @buff) end,
      3_000,
      "the Medic never got Danger Zone's Empower (60918)"
    )
  end

  test "the same foe gives the Empower once per cooldown, not every tick", ctx do
    {player, _creature} = medic(ctx, 2, 5.0)
    eventually(fn -> has?(auras(ctx, player), @buff) end, 3_000, "no Empower")
    Process.sleep(2_000)

    buffs = Enum.count(Map.values(auras(ctx, player)), &(&1.spell4_id == @buff))
    assert buffs == 1, "#{buffs} Empowers from one foe within its cooldown"
  end

  test "no foe within 8 m, no Empower", ctx do
    {player, creature} = medic(ctx, 3, 20.0)
    Process.sleep(2_000)
    refute has?(auras(ctx, player), @buff), "Empower with no foe within 8 m"
    refute has?(creature_auras(ctx, creature), @cooldown), "cooldown on a foe 20 m away"
  end
end
