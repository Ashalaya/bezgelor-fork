defmodule BezgelorWorld.Spell.StalkerPounceTest do
  @moduledoc """
  The Stalker's Pounce with no foe in reach (player reports 596, 599, 1143, 1428: "Pressing the
  button puts it on cooldown and doesnt move the character at all").

  Client data: Pounce (Spell4Base 26865; Spell4 42676, tiers 2-9 60519-60526) is an area spell
  that takes the nearest foe within 25 m (Spell4AoeTarget 42676: constraints 404, one target,
  0-25 m, closest) and casts "Pounce - Blink to Target" (Spell4Base 26866: ForcedMove kind 9 to
  that foe) on it through its only Proxy row. The client has a second leap, "Pounce - Blink no
  Target" (Spell4Base 26867; Spell4 42678, tiers 2-9 60535-60542): ForcedMove kind 3, 25 m along
  the caster's facing in 250 ms, then (450 ms) the Pounce AE 42683 (snare, Swiftness). No client
  row casts it; which press did is not in the data (archive: the 2014-07-31 notes list Pounce
  among the "forward movement spells", the 2015-05-05 notes speak of a Pounce where "no enemies
  are hit"). So the no-foe leap is designed and behind `:pounce_without_foe`, on by default
  (issue 1001 expects it; `POUNCE_WITHOUT_FOE=off` turns it off).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @pounce 26_865
  @gate 20_325

  setup do
    previous = Application.get_env(:bezgelor_world, :pounce_without_foe)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:bezgelor_world, :pounce_without_foe),
        else: Application.put_env(:bezgelor_world, :pounce_without_foe, previous)
    end)

    :ok
  end

  defp switch(on?), do: Application.put_env(:bezgelor_world, :pounce_without_foe, on?)

  defp player(class) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 10) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp creature(n, position) do
    %{
      guid: 0x4000_0000 + n,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 3,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{}
    }
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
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

  # Cast, then run every scheduled execution and delayed proxy in time order, as
  # class_mechanics_test does. Returns [{time, action}].
  defp run(request, unit, units) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    drain(caster, unit, Enum.map(actions, &{0, &1}), [], world(units))
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [{t, action} | rest], done, world) do
    case action do
      {:schedule, delay, id} ->
        {caster, more} = Caster.execute(caster, id, unit, t + delay, world)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world)

      {:delayed_cast, delay, request} ->
        {caster, more} = Caster.cast(caster, request, unit, t + delay)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world)

      # A row with its own delay (Gate's blink) lands when it is due, as the zone does it.
      {:impact, delay, _target, landed, _blocked} ->
        queue = Enum.sort_by(rest ++ Enum.map(landed, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world)

      _ ->
        drain(caster, unit, rest, [{t, action} | done], world)
    end
  end

  defp moves(timed, guid), do: for({t, {:forced_move, ^guid, to}} <- timed, do: {t, to})
  defp successes(timed), do: for({_t, {:spell_success, id, _hit}} <- timed, do: id)

  defp flat({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  describe "Pounce with no foe in reach" do
    test "leaps 25 m along the caster's facing when the switch is on (reports 596, 599, 1143, 1428)" do
      switch(true)
      unit = player(5)
      timed = run(%{spell4_base_id: @pounce}, unit, [])

      assert [{_t, to}] = moves(timed, unit.guid)
      assert_in_delta flat(to, @pos), 25.0, 0.01
      assert_in_delta flat(to, ahead(25.0)), 0.0, 0.01
      # Blink no Target, then its Pounce AE (42683) and the AE's Swiftness (75208).
      assert 42_678 in successes(timed)
      assert 42_683 in successes(timed)
      assert 75_208 in successes(timed)
    end

    test "on by default, with no switch set, it leaps (issue 1001: the expected behaviour)" do
      # No switch(...) call: the configured default decides.
      unit = player(5)
      timed = run(%{spell4_base_id: @pounce}, unit, [])

      assert [{_t, to}] = moves(timed, unit.guid)
      assert_in_delta flat(to, @pos), 25.0, 0.01
    end

    test "tier 9 leaps with Blink no Target's tier 9 (60542)" do
      switch(true)
      unit = player(5)
      timed = run(%{spell4_base_id: @pounce, tier: 9}, unit, [])

      assert 60_542 in successes(timed)
      assert [{_t, to}] = moves(timed, unit.guid)
      assert_in_delta flat(to, @pos), 25.0, 0.01
    end

    test "control: with the switch off it does not move, as before" do
      switch(false)
      unit = player(5)
      timed = run(%{spell4_base_id: @pounce}, unit, [])

      assert moves(timed, unit.guid) == []
      refute 42_678 in successes(timed)
    end
  end

  describe "controls" do
    test "Pounce with a foe in reach leaps to the foe, never also forward (switch on)" do
      switch(true)
      foe = creature(1, ahead(10.0))
      unit = player(5)
      timed = run(%{spell4_base_id: @pounce}, unit, [foe])

      assert [{_t, to}] = moves(timed, unit.guid)
      assert flat(to, foe.position) <= 1.5 + 0.01
      assert 42_677 in successes(timed)
      refute 42_678 in successes(timed)
    end

    test "another class's leap is unchanged: Gate still blinks 20 m (switch on)" do
      switch(true)
      unit = player(7)
      timed = run(%{spell4_base_id: @gate}, unit, [])

      assert [{_t, to}] = moves(timed, unit.guid)
      assert_in_delta flat(to, @pos), 20.0, 0.01
    end
  end
end
