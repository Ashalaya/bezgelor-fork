defmodule BezgelorWorld.Spell.PreparationBuffsTest do
  @moduledoc """
  Stalker Preparation (Spell4Base 32921): "At the end of the channel, gain an Empower and a Defense"
  (text 463323 and one per tier). Both are effects of one buff, also named Preparation:
  the two ForcedAction rows of "Preparation - Proxy Buff"
  (Spell4Base 32954), which no client row casts. Durations and chances below are the tooltips' (the
  chance rises by 1% and the duration by 0.5 s a tier, from 8% and 4 s).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, ForcedAction, PlayerProperties}

  # In-game tier => {Preparation, its buff, chance, duration in ms}.
  @tiers for tier <- 0..8,
             do:
               {tier, if(tier == 0, do: 50_184, else: 60_139 + tier),
                if(tier == 0, do: 50_237, else: 60_147 + tier), 0.08 + tier * 0.01,
                4_000 + tier * 500}

  defp stalker do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(5, 50),
      alive?: true,
      class: 5,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp run(spell4_id, until) do
    unit = stalker()
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, tier: 1}, unit, 0)
    drain(caster, unit, Enum.map(actions, &{0, &1}), [], until)
  end

  defp drain(caster, _unit, [], done, _until), do: {caster, Enum.reverse(done)}

  defp drain(caster, unit, [{t, {:schedule, delay, id} = action} | rest], done, until)
       when t + delay <= until do
    {caster, more} = Caster.execute(caster, id, unit, t + delay, world())
    queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
    drain(caster, unit, queue, [{t, action} | done], until)
  end

  defp drain(caster, unit, [{t, action} | rest], done, until),
    do: drain(caster, unit, rest, [{t, action} | done], until)

  # What the buff's auras do, in the order they were applied.
  defp buffs(timed, spell4_id) do
    for {t, {:apply_aura, _guid, %{spell4_id: ^spell4_id} = aura}} <- timed,
        do: {t, aura.forced_action, aura}
  end

  # What an end at 1.2 s sets off, run until `until`.
  defp follow(caster, actions, until) do
    {_caster, timed} = drain(caster, stalker(), Enum.map(actions, &{1_200, &1}), [], until)
    timed
  end

  for {tier, spell, buff, chance, duration} <- @tiers do
    test "T#{tier}: the whole channel gives the buff, with its crit and deflect rolls" do
      {_caster, timed} = run(unquote(spell), 10_000)

      assert [{t, {:extra_roll, :crit, crit}, a}, {t, {:extra_roll, :deflect, deflect}, _b}] =
               timed |> buffs(unquote(buff)) |> Enum.sort_by(fn {_t, {_, kind, _}, _} -> kind end)

      assert t >= 3_000
      assert_in_delta crit, unquote(chance), 0.0001
      assert_in_delta deflect, unquote(chance), 0.0001
      assert a.duration == unquote(duration)
    end
  end

  test "nothing before the channel ends" do
    {caster, timed} = run(60_142, 1_200)
    assert buffs(timed, 60_150) == []
    assert Caster.casting?(caster)
  end

  test "the player stopping the channel early gives no buff" do
    {caster, _timed} = run(60_142, 1_200)
    [cast_id] = Map.keys(caster.pending)
    {caster, actions} = Caster.stop(caster, cast_id, stalker(), 1_200)
    refute Caster.casting?(caster)
    assert caster |> follow(actions, 10_000) |> buffs(60_150) == []
  end

  # Impale and Punish may be cast while another cast runs (propertyFlags 0x1).
  for {name, spell} <- [{"Impale", 38_779}, {"Punish", 48_584}] do
    test "#{name} pressed during the channel leaves it, and the buff comes at its end" do
      {caster, timed} = run(60_142, 1_200)
      [channel] = Map.keys(caster.pending)
      unit = Map.put(stalker(), :vitals, %{3 => 100.0})
      {caster, actions} = Caster.cast(caster, %{spell4_id: unquote(spell), tier: 1}, unit, 1_200)
      assert Map.has_key?(caster.pending, channel)

      left = for {t, {:schedule, delay, _id}} = due <- timed, t + delay > 1_200, do: due
      {_caster, timed} = drain(caster, unit, left ++ Enum.map(actions, &{1_200, &1}), [], 10_000)
      assert [{t, _, _}, {t, _, _}] = buffs(timed, 60_150)
      assert t >= 3_000
    end
  end

  test "a stun or death gives no buff" do
    {caster, _timed} = run(60_142, 1_200)
    {caster, actions} = Caster.interrupt(caster, 0x10, stalker(), 1_200)
    refute Caster.casting?(caster)
    assert caster |> follow(actions, 10_000) |> buffs(60_150) == []
  end

  describe "the rule" do
    test "is only for Preparation's own rows" do
      rows = Store.get_spell4_effects(50_237)
      assert length(rows) == 2

      for row <- rows do
        assert {:extra_roll, _kind, _chance} = ForcedAction.rule(row)
        # The same row on a spell nobody checked, a limited number of hits, a spell group.
        assert ForcedAction.rule(%{row | spellId: 999_999}) == nil
        assert ForcedAction.rule(Map.put(row, :dataBits01, 1)) == nil
        assert ForcedAction.rule(Map.put(row, :dataBits05, 333)) == nil
      end
    end

    test "ends with the buff" do
      auras = %{
        1 => %{forced_action: {:extra_roll, :crit, 0.08}, expires_at: 60},
        2 => %{forced_action: {:extra_roll, :deflect, 0.09}, expires_at: 60},
        3 => %{expires_at: nil}
      }

      assert ForcedAction.extra_rolls(auras, 59) == %{crit: 0.08, deflect: 0.09}
      assert ForcedAction.extra_rolls(auras, 60) == %{}
    end
  end

  describe "the rolls" do
    @hit_row %{
      id: 140_383,
      spellId: 58_591,
      targetFlags: 4,
      effectType: 8,
      damageType: 1,
      dataBits00: 1_065_353_216,
      parameterType02: 10,
      parameterValue02: 100.0
    }
    @unit %{level: 50, health: 100_000, max_health: 100_000, shield: 0, max_shield: 0}

    # Each chance roll in turn takes the next of `rolls` (the last one repeats).
    defp rolls(rolls) do
      {:ok, agent} = Agent.start_link(fn -> rolls end)

      fn
        95, 103 ->
          100

        1, 10_000 ->
          Agent.get_and_update(agent, fn
            [r] -> {r, [r]}
            [r | rest] -> {r, rest}
          end)
      end
    end

    defp unit(extra \\ %{}), do: Map.merge(@unit, %{properties: %{}, extra_rolls: extra})

    defp result(attacker, victim, roll) do
      case DamageCalculator.calculate(attacker, victim, @hit_row, random: rolls(roll)) do
        :deflect -> :deflect
        {:hit, d} -> d.combat_result
      end
    end

    test "the crit effect is one more roll for a critical hit" do
      # 8%: a roll of 800 in 10,000 is the last that succeeds.
      assert result(unit(%{crit: 0.08}), unit(), [9_999, 800]) == 1
      assert result(unit(%{crit: 0.08}), unit(), [9_999, 801]) == 2
      assert result(unit(), unit(), [9_999, 1]) == 2
    end

    test "the deflect effect is one more roll to deflect" do
      assert result(unit(), unit(%{deflect: 0.08}), [9_999, 800]) == :deflect
      assert result(unit(), unit(%{deflect: 0.08}), [9_999, 801, 9_999]) == 2
      assert result(unit(), unit(), [9_999, 1, 9_999]) != :deflect
    end

    test "the crit effect does not deflect and the deflect effect does not crit" do
      assert result(unit(), unit(%{crit: 1.0}), [9_999]) == 2
      assert result(unit(%{deflect: 1.0}), unit(), [9_999]) == 2
    end
  end
end
