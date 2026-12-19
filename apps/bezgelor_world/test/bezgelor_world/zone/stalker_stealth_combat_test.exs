defmodule BezgelorWorld.Zone.StalkerStealthCombatTest do
  @moduledoc """
  GitHub #2509: the Stalker's Nano Skin innate stealth, used in a fight, made the creature drop the
  Stalker and reset its encounter. So the Stalker left combat, the proc "On Exit Combat: Stealth -
  Cooldown" (63366, trigger 44) reset the innate's cooldown, and the innate could be used again and
  again with its buff always up (Lethal: attacks from stealth have a 100% chance to crit).

  The client's own texts (texts.json in `BEZGELOR_DATA_DIR`) say a Stalker stealthed in a fight is
  still in it:

    * 760695 / 760696, the innate's "Active:" text (Spell4 46073, 46074): "Enter Stealth, making
      you invisible to foes unless detected. ... No cooldown while out of combat." The innate has a
      cooldown in combat, and using it does not take the Stalker out of combat; 63366's reset is
      the "no cooldown while out of combat" rule, for really leaving combat.
    * All three stances (436111 Lethal, 436114 Evasive, 311112 Tactical) read "Exiting Stealth in
      combat grants ...": a Stalker is stealthed while still in combat.

  The explicit drops stay: Tactical Retreat's own threat drop (spell 34298, ThreatModification on
  the Stalker's target), Void Slip's plane change ("drops the caster from any creature threat
  lists"), the gadget whose text is 473260 ("Causes the Stalker to instantly enter Stealth and drop
  combat", Spell4 52608, item "Aileron's Veil", ItemSpecial 6347), and a player the creature is no
  longer shown.

  Stealth still keeps a player out of a fight starting (`aggro_target/3`): this file starts each
  fight itself, and its last two tests check that a stealthed Stalker is neither aggroed nor pulls a
  second creature into a fight.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @stalker 5
  # The three Nano Skin stances' stealth (Class spell4IdInnateAbilityActive00..02 for class 5):
  # Offensive (Lethal), Defensive (Evasive), Agile (Tactical).
  @innate [{"Lethal", 46_073}, {"Evasive", 46_074}, {"Tactical", 38_782}]
  # The Lethal stance's passive (45057) and its first proc row's effect: its presence is what makes
  # 63366 fire on leaving combat.
  @stance_passive_effect 147_119
  # Tactical Retreat (Spell4Base 23281): its cast is Spell4 38912, which drops threat with 34298.
  @tactical_retreat 23_281
  # Void Slip, tier 1.
  @void_slip 58_428
  # "Gadget - Vanish" (Spell4Base 34514), tier 1.
  @vanish 52_608

  setup do
    # The stance passive holds the left-combat proc (63366); it goes on at zone entry.
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)

    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)

    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp in_combat?(zone, guid), do: MapSet.member?(zone_state(zone).players_in_combat, guid)

  defp on_list?(zone, creature, guid),
    do: Map.has_key?(creature(zone, creature).ai.threat_table, guid)

  defp remaining_cooldowns(zone, guid) do
    caster = zone_state(zone).player_info[guid].caster
    Caster.remaining_cooldowns(caster, System.monotonic_time(:millisecond))
  end

  # The stance's passive (and so its left-combat proc) is on the Stalker.
  defp stance_passive?(zone, guid) do
    Enum.any?(Map.get(zone_state(zone).player_info[guid], :auras, %{}), fn {_, aura} ->
      aura.effect_id == @stance_passive_effect
    end)
  end

  defp stealthed?(zone, guid),
    do: BezgelorWorld.Zone.PlayerAuras.stealthed?(zone_state(zone).player_info[guid])

  # A Stalker standing ready, its stance passive on.
  defp a_stalker(zone, id \\ 10, opts \\ []) do
    player =
      enter_player(zone, id,
        class: @stalker,
        level: 15,
        position: Keyword.get(opts, :position, @pos),
        health: 1_000_000,
        report: false,
        connection: Keyword.get_lazy(opts, :connection, fn -> connection(id, report: false) end)
      )

    unless opts[:no_passive] do
      eventually(
        fn -> stance_passive?(zone, player) end,
        5_000,
        "the stance passive never landed"
      )
    end

    player
  end

  # A creature in a fight with `players`: each hurts it once (threat and combat). Returns
  # `{guid, health left}`. With `passive: true` it only fights back, so a dropped fight stays
  # dropped (a passive creature does not take a player on again).
  defp fight(zone, world_id, players, opts \\ []) do
    creature =
      spawn_creature(world_id, ahead(@pos, 0.0, Keyword.get(opts, :distance, 5.0)),
        health: 100_000,
        level: 15
      )

    if Keyword.get(opts, :passive, false) do
      :ok =
        Instance.update_creature(zone, creature, fn c ->
          c |> Map.put(:script_flags, %{passive: true}) |> Map.put(:auto_attack, false)
        end)
    end

    for player <- players do
      assert {:ok, :damaged, _} = Instance.damage_creature(zone, creature, player, 1_000)
    end

    eventually(
      fn -> creature(zone, creature).ai.state == :combat end,
      5_000,
      "the creature never fought"
    )

    for player <- players do
      eventually(fn -> in_combat?(zone, player) end, 5_000, "the player never entered combat")
      assert on_list?(zone, creature, player)
    end

    {creature, creature(zone, creature).entity.health}
  end

  # A stealth that keeps the fight: once several creature ticks (250 ms each) have gone by since the
  # stealth landed, the creature is still fighting the Stalker, has not healed back to full and has
  # not evaded, and the innate is still on its own cooldown (63366 did not reset it).
  defp assert_fight_goes_on(zone, player, creature, health, innate) do
    # The fight must go on for a stretch of time, not just at the instant the stealth lands: wait out
    # several creature ticks (250 ms each) and then check it. Polling a condition that already holds
    # would pass at once.
    Process.sleep(1_000)

    c = creature(zone, creature)
    assert c.ai.state == :combat, "the creature left the fight (#{inspect(c.ai.state)})"
    assert on_list?(zone, creature, player), "the Stalker dropped off the threat list"
    assert c.entity.health == health, "the creature healed to #{c.entity.health} from #{health}"
    assert in_combat?(zone, player), "the Stalker left combat"

    remaining = remaining_cooldowns(zone, player)

    assert (remaining[innate] || 0) > 15_000,
           "the innate's cooldown was reset: #{inspect(remaining[innate])}"

    shared =
      zone
      |> zone_state()
      |> Map.fetch!(:player_info)
      |> Map.fetch!(player)
      |> Map.fetch!(:caster)
      |> Caster.remaining_shared_cooldowns(System.monotonic_time(:millisecond))

    assert {innate, shared_ms} = shared[182],
           "the shared cooldown was reset: #{inspect(shared[182])}"

    assert shared_ms > 15_000
  end

  for {name, innate} <- @innate do
    test "a solo Stalker in #{name} stance is still in the fight after the innate stealth", ctx do
      player = a_stalker(ctx.zone)
      {creature, health} = fight(ctx.zone, ctx.world_id, [player])

      cast(ctx.zone, player, {:spell4, unquote(innate)})

      eventually(
        fn -> stealthed?(ctx.zone, player) end,
        5_000,
        "the innate never stealthed the Stalker"
      )

      assert_fight_goes_on(ctx.zone, player, creature, health, unquote(innate))
    end
  end

  test "a grouped Stalker is still in the fight after the innate stealth", ctx do
    player = a_stalker(ctx.zone, 10)

    ally =
      enter_player(ctx.zone, 11,
        class: 1,
        level: 15,
        position: @pos,
        health: 1_000_000,
        report: false
      )

    {creature, health} = fight(ctx.zone, ctx.world_id, [player, ally])

    cast(ctx.zone, player, {:spell4, 46_073})

    eventually(
      fn -> stealthed?(ctx.zone, player) end,
      5_000,
      "the innate never stealthed the Stalker"
    )

    assert_fight_goes_on(ctx.zone, player, creature, health, 46_073)

    # The ally it was already fighting is untouched.
    assert on_list?(ctx.zone, creature, ally)
    assert in_combat?(ctx.zone, ally)
  end

  test "Tactical Retreat still drops the Stalker's threat, and the creature resets", ctx do
    player = a_stalker(ctx.zone)
    # The threat drop of 34298 is a 10 m circle round the Stalker, and a passive creature does not
    # take the Stalker on again once it has dropped it.
    {creature, health} = fight(ctx.zone, ctx.world_id, [player], passive: true)

    cast(ctx.zone, player, @tactical_retreat)

    eventually(
      fn -> not on_list?(ctx.zone, creature, player) end,
      5_000,
      "Tactical Retreat did not drop the Stalker's threat"
    )

    eventually(fn -> not in_combat?(ctx.zone, player) end, 5_000, "the Stalker stayed in combat")

    # Its only attacker gone, the creature resets: home and back to full health.
    eventually(
      fn -> creature(ctx.zone, creature).ai.state in [:evade, :idle, :patrol] end,
      5_000,
      "the creature never left the fight"
    )

    eventually(
      fn -> creature(ctx.zone, creature).entity.health > health end,
      5_000,
      "the creature never reset (health still #{creature(ctx.zone, creature).entity.health})"
    )
  end

  test "the Vanish gadget still drops combat, as its text says", ctx do
    # "Gadget - Vanish" (Spell4 52608, the item "Aileron's Veil"): "Causes the Stalker to instantly
    # enter Stealth and drop combat" (texts 473260, 566301). Any player may use the gadget, and its
    # only effect row is the stealth, so its drop is on the spell (`Spell.AuraEffects`).
    player = a_stalker(ctx.zone)
    {creature, health} = fight(ctx.zone, ctx.world_id, [player], passive: true)

    cast(ctx.zone, player, {:spell4, @vanish})

    eventually(
      fn -> not on_list?(ctx.zone, creature, player) end,
      5_000,
      "the Vanish gadget did not drop the Stalker's threat"
    )

    eventually(fn -> not in_combat?(ctx.zone, player) end, 5_000, "the Stalker stayed in combat")

    eventually(
      fn -> creature(ctx.zone, creature).entity.health > health end,
      5_000,
      "the creature never reset"
    )
  end

  test "Void Slip's plane change still drops the Stalker from the fight", ctx do
    # The Void is not a Stalker ability; any player can be given the spell.
    player =
      enter_player(ctx.zone, 12,
        class: 7,
        level: 15,
        position: @pos,
        health: 1_000_000,
        report: false
      )

    {creature, _health} = fight(ctx.zone, ctx.world_id, [player])

    cast(ctx.zone, player, {:spell4, @void_slip}, 0)

    eventually(
      fn -> not on_list?(ctx.zone, creature, player) end,
      5_000,
      "the Void did not drop the player"
    )

    eventually(fn -> not in_combat?(ctx.zone, player) end, 5_000, "the player stayed in combat")
  end

  test "really leaving the fight still fires 63366 and resets the innate's cooldown", ctx do
    player = a_stalker(ctx.zone)
    {creature, _health} = fight(ctx.zone, ctx.world_id, [player])

    cast(ctx.zone, player, {:spell4, 46_073})

    eventually(
      fn -> stealthed?(ctx.zone, player) end,
      5_000,
      "the innate never stealthed the Stalker"
    )

    assert (remaining_cooldowns(ctx.zone, player)[46_073] || 0) > 15_000

    # The fight ends for real: the creature dies.
    assert {:ok, :killed, _} = Instance.damage_creature(ctx.zone, creature, player, 1_000_000)

    eventually(fn -> not in_combat?(ctx.zone, player) end, 5_000, "the Stalker stayed in combat")

    eventually(
      fn -> (remaining_cooldowns(ctx.zone, player)[46_073] || 0) <= 250 end,
      5_000,
      "63366 did not reset the innate's cooldown: #{inspect(remaining_cooldowns(ctx.zone, player)[46_073])}"
    )
  end

  # Guards: stealth keeps a player on a list they are already on, and nothing more. A creature still
  # does not take a stealthed player on as a new target (`aggro_candidates/4`).

  # A player standing ready to be seen by the creatures the test spawns (`view/2`).
  defp a_player(zone, id, position) do
    conn = connection(id, report: false)

    guid =
      enter_player(zone, id,
        class: 1,
        level: 15,
        position: position,
        health: 1_000_000,
        report: false,
        connection: conn
      )

    {guid, conn}
  end

  # Out of the creature's aggro range (15 m plus hit radii), and 6 m from it.
  @far {1100.0, 10.0, 1000.0}
  @near {1006.0, 10.0, 1000.0}

  test "a stealthed Stalker who walks up to a hostile creature is not aggroed; an unstealthed player is",
       ctx do
    conn = connection(10, report: false)
    player = a_stalker(ctx.zone, 10, position: @far, connection: conn)

    cast(ctx.zone, player, {:spell4, 46_073})

    eventually(
      fn -> stealthed?(ctx.zone, player) end,
      5_000,
      "the innate never stealthed the Stalker"
    )

    refute in_combat?(ctx.zone, player)

    creature = spawn_creature(ctx.world_id, @pos, health: 100_000, level: 15)
    view(creature, conn)

    Instance.player_moved(ctx.zone, player, @near, nil)
    # Several creature ticks (250 ms each) with the Stalker in range.
    Process.sleep(1_500)

    assert stealthed?(ctx.zone, player)
    refute on_list?(ctx.zone, creature, player), "the creature took on a stealthed Stalker"
    refute in_combat?(ctx.zone, player)
    refute creature(ctx.zone, creature).ai.state == :combat

    # Control: the same walk without stealth is seen and aggroed.
    {other, other_conn} = a_player(ctx.zone, 11, @far)
    view(creature, other_conn)
    Instance.player_moved(ctx.zone, other, @near, nil)

    eventually(
      fn -> on_list?(ctx.zone, creature, other) end,
      5_000,
      "the creature never aggroed an unstealthed player at the same spot"
    )

    refute on_list?(ctx.zone, creature, player), "the creature took on the stealthed Stalker too"
  end

  test "a stealthed Stalker in a fight does not pull a second, idle creature into it", ctx do
    conn = connection(10, report: false)
    player = a_stalker(ctx.zone, 10, connection: conn)
    # A passive creature does not swing, so nothing breaks the stealth.
    {_first, _health} = fight(ctx.zone, ctx.world_id, [player], passive: true)

    cast(ctx.zone, player, {:spell4, 46_073})

    eventually(
      fn -> stealthed?(ctx.zone, player) end,
      5_000,
      "the innate never stealthed the Stalker"
    )

    # A second hostile creature, idle, 8 m behind the Stalker: within its aggro range.
    second = spawn_creature(ctx.world_id, ahead(@pos, 0.0, -8.0), health: 100_000, level: 15)
    view(second, conn)
    Process.sleep(1_500)

    assert stealthed?(ctx.zone, player)
    refute on_list?(ctx.zone, second, player), "the second creature took on the stealthed Stalker"
    refute creature(ctx.zone, second).ai.state == :combat, "the second creature joined the fight"

    # Control: an unstealthed player at the Stalker's side is aggroed by the second creature.
    {other, other_conn} = a_player(ctx.zone, 11, @pos)
    view(second, other_conn)

    eventually(
      fn -> on_list?(ctx.zone, second, other) end,
      5_000,
      "the second creature never aggroed an unstealthed player at the same spot"
    )

    refute on_list?(ctx.zone, second, player),
           "the second creature took on the stealthed Stalker too"
  end
end
