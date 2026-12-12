defmodule BezgelorWorld.Combat.MissileTargetGoneTest do
  @moduledoc """
  A missile's hit is timed by the client (the ServerSpellGo lists its number at the cast, and the
  client shows the number and makes its combat log line when the missile lands, WildStar64.exe
  0x1405d77a0), and the server applies the hit then (`Zone.Instance` `{:spell_impact, ...}`). When
  its target is gone by then the server lands nothing, and sends no combat log entry of its own: the
  only trace of the missed hit is the number the Go already listed, which the client still shows (it
  cannot be taken back; the client's own rule, 0x1405d79f0, is that the number belongs to the cast).

  A player's bolt (Spell4 23081: one Damage row at the primary target, timed by its missile) at a
  creature that dies while the bolt flies:

    * the Go at the cast lists the creature with its number;
    * at the impact no health is taken, no threat is made, and no ServerCombatLog entry is sent.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @world 8
  @snowstalker 11_441
  @yeti_display 22_384
  @bolt 23_081

  setup do
    zone = start_zone(world_id: @world, instance_id: 850_000 + System.unique_integer([:positive]))
    player = enter(zone, connection(), position: {84.0, -100.0, 50.0})
    mob = yeti(zone, {94.0, -100.0, 50.0})
    {:ok, zone: zone, player: player, mob: mob}
  end

  # A passive yeti at `position`, hostile to the Exile player (Faction 170).
  defp yeti(zone, position) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: @snowstalker,
            display_info: @yeti_display,
            position: position,
            level: 3,
            health: 1_000,
            max_health: 1_000
        }

        entity = Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:ai, AI.new(position, wander_enabled: false))
        |> Map.put(:spawn_def, %{faction1: 170, faction2: 170, entity_type: 0})
        |> Map.put(:spawn_position, position)
        |> Map.put(:script_flags, %{passive: true})
      end)

    guid
  end

  defp creature_health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  defp shot(zone, player, mob) do
    Instance.cast_spell(zone, player, %{spell4_id: @bolt, target_id: mob, user_initiated: false})
    await_packet(:server_spell_go)
  end

  test "a creature that dies while the bolt flies takes nothing, and no log entry is sent", %{
    zone: zone,
    player: player,
    mob: mob
  } do
    go = SpellPacketDecode.go(shot(zone, player, mob))

    # What the client was told at the cast: the creature, with a number.
    assert [%{unit_id: ^mob, effects: [%{damage: %{adjusted: amount}}]}] =
             Enum.filter(go.targets, &(&1.unit_id == mob))

    assert amount >= 0

    # Dead before the bolt arrives.
    :ok =
      Instance.update_creature(zone, mob, fn c ->
        %{c | entity: %{c.entity | health: 0}, ai: %{c.ai | state: :dead}}
      end)

    packets = collect_packets(1_500)

    assert creature_health(zone, mob) == 0

    refute Enum.any?(packets, &match?({:server_combat_log, _}, &1)),
           "a combat log entry for a hit that did not land"

    refute Enum.any?(packets, &match?({:server_entity_aggro_switch, _}, &1)),
           "the dead creature turned on the player"
  end
end
