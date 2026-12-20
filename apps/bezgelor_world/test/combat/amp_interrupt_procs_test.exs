defmodule BezgelorWorld.Combat.AmpInterruptProcsTest do
  @moduledoc """
  AMPs on the interrupt triggers (`Spell.Procs`), in a real zone instance:

    * Concerted Effort (Medic AMP 766): "When your casting is interrupted your active cooldowns are
      reduced by -1000s" (trigger 236, row 141649 casts the instant 60758). The Medic is in the middle of
      Recharge (2 s cast) when a creature's stun lands.
    * Shock & Awe (Spellslinger AMP 279): "Interrupting or Stunning a foe grants you an Empower for 5s"
      (trigger 156, row 199229 casts 61345; the stun must come from a Spellslinger spell, group 365).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.{Caster, Procs}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4
  @spellslinger 7

  # Concerted Effort: augment 59033, its proc row 141649.
  @concerted_effort 766
  @concerted_row 141_649
  # Shock & Awe: augment 61174, its Empower 61345.
  @shock_and_awe 279
  @shock_empower 61_345

  # Recharge (Medic, 2000 ms cast on itself; needs one Actuator, vital 6).
  @recharge 42_596
  # Gate's stun (Spellslinger, group 365).
  @gate_stun 30_436

  @stun 0

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp, class) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(via(ctx.zone), {:spec_auras, player, [], [augment]})

      eventually(
        fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp proc_fired(ctx, player, row) do
    auras(ctx, player)
    |> Map.values()
    |> Enum.find_value(0, &(&1[:effect_id] == row and get_in(&1, [:proc, :fired])))
  end

  defp creature(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp stun_aura(caster, spell4) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: spell4,
      type: 4,
      cc_state: @stun,
      caster_guid: caster,
      duration: 2_000,
      persistence: []
    }
  end

  # The Medic starts Recharge: its cast is under way in the zone's caster.
  defp start_cast(ctx, medic) do
    :sys.replace_state(via(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(medic) |> Map.update(:vitals, %{6 => 1}, &Map.put(&1, 6, 1))
      now = System.monotonic_time(:millisecond)
      {caster, _actions} = Caster.cast(state.player_info[medic].caster, %{spell4_id: @recharge}, unit, now)
      put_in(state.player_info[medic].caster, caster)
    end)

    assert map_size(zone_state(ctx.zone).player_info[medic].caster.pending) > 0, "Recharge did not start"
  end

  test "the interrupt AMPs listen on their triggers; Payback and the Esper's On Start row do not (yet)" do
    for {spell4, row, trigger} <- [{59_033, 141_649, 236}, {61_174, 148_824, 206}, {61_174, 199_229, 156}] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # Payback: its rows need prerequisite 17704 (type 191, no rule).
    refute Procs.listens?(%{spell4_id: 57_346, effect_id: 136_904, proc: %{trigger: 236}})
    refute Procs.listens?(%{spell4_id: 75_261, effect_id: 194_025, proc: %{trigger: 206}})
  end

  test "Concerted Effort: a creature's stun that interrupts a cast fires it; a stun with no cast does not", ctx do
    medic = holder(ctx, 941, @concerted_effort, @medic)
    foe = creature(ctx)

    # No cast under way: nothing is interrupted.
    send(via(ctx.zone), {:creature_spell_impact, foe, medic, [{:apply_aura, medic, stun_aura(foe, 3_941)}], nil})
    Process.sleep(300)
    assert proc_fired(ctx, medic, @concerted_row) == 0

    Process.sleep(2_000)
    start_cast(ctx, medic)
    send(via(ctx.zone), {:creature_spell_impact, foe, medic, [{:apply_aura, medic, stun_aura(foe, 3_941)}], nil})

    eventually(
      fn -> proc_fired(ctx, medic, @concerted_row) == 1 end,
      3_000,
      "Concerted Effort's proc did not fire after the interrupt; auras: #{inspect(ids(ctx, medic))}"
    )
  end

  test "Shock & Awe: the Spellslinger's stun on a foe brings the Empower", ctx do
    slinger = holder(ctx, 942, @shock_and_awe, @spellslinger)
    foe = creature(ctx)

    send(via(ctx.zone), {:spell_impact, slinger, foe, [{:apply_aura, foe, stun_aura(slinger, @gate_stun)}], nil})

    eventually(
      fn -> has?(ctx, slinger, @shock_empower) end,
      3_000,
      "no Shock & Awe Empower (#{@shock_empower}) after a stun; auras: #{inspect(ids(ctx, slinger))}"
    )
  end

  test "without the AMP a stun on a foe brings nothing", ctx do
    slinger = holder(ctx, 943, nil, @spellslinger)
    foe = creature(ctx)

    send(via(ctx.zone), {:spell_impact, slinger, foe, [{:apply_aura, foe, stun_aura(slinger, @gate_stun)}], nil})
    Process.sleep(400)
    refute has?(ctx, slinger, @shock_empower)
  end
end
