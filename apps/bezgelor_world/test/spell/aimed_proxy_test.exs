defmodule BezgelorWorld.Spell.AimedProxyTest do
  @moduledoc """
  A player's cast the server makes at another unit (a proxy row's spell cast at the unit the proxy
  hit) names the caster as caster (0x1) and that unit as primary target (0x2) in its
  InitialPositions, and places its target rows (TelegraphDamage targetTypeFlags 0x2) on that unit.

  The Spellslinger's Rapid Fire: its Tap (Spell4 35356) proxies Damage 1 (35360) onto each foe in
  the tap's circle 25 m ahead. 35360's rows 204 (the hidden hit area) and 137 (drawn, 0x1000) are
  target rows. The client draws 137 at each InitialPosition whose TargetFlags share a bit with its
  targetTypeFlags (WildStar64.exe 0x140546e60), so with only the caster named (0x2 in the start,
  0x3 in the Go) it was drawn under the player, and a start without 0x1 played none of 35360's
  caster visuals: its gunfire sound (Spell4Visual 5808, stage 1, targetTypeFlags 0x1).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode

  @tap 35_356
  @damage 35_360

  @pos {100.0, 0.0, 100.0}
  @player %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    position: @pos,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 10,
    health: 1_000,
    max_health: 1_000,
    properties: %{35 => 1_000.0}
  }

  defp creature(position) do
    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 10,
      health: 100_000,
      max_health: 100_000,
      alive?: true,
      properties: %{}
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        _, max -> max
      end,
      effect_id: fn -> 1 end
    }
  end

  # The point of the Tap's drawn circle (row 2196: 6 m, 25 m ahead of the caster).
  defp tap_point do
    {:ok, tap} = Store.get(:spells, @tap)

    tap
    |> Caster.telegraphs(@player)
    |> Enum.find(&(&1.telegraph_damage.id == 2196))
    |> Map.fetch!(:position)
  end

  # Positions go over the wire as float32.
  defp close?({x, y, z}, {a, b, c}),
    do: abs(x - a) < 0.01 and abs(y - b) < 0.01 and abs(z - c) < 0.01

  defp target_rows(spell4_id) do
    for td <- Store.get_spell4_telegraphs(spell4_id),
        band(Map.get(td, :targetTypeFlags, 0), 0x2) != 0,
        do: td.id
  end

  defp run_until_go(caster, actions, unit, world, now \\ 0) do
    case Enum.find(actions, &match?({:schedule, _, _}, &1)) do
      {:schedule, delay, id} ->
        {caster, actions} = Caster.execute(caster, id, unit, now + delay, world)

        case for({_, :server_spell_go, bin} <- actions, do: SpellPacketDecode.go(bin)) do
          [go | _] -> {caster, actions, go}
          [] -> run_until_go(caster, actions, unit, world, now + delay)
        end
    end
  end

  test "Rapid Fire's Damage 1 has target rows to draw on its foe" do
    assert 137 in target_rows(@damage)
    assert 204 in target_rows(@damage)
  end

  test "the Tap's proxied Damage starts at the foe, with the player as caster" do
    foe = creature(tap_point())
    world = world([foe])

    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @tap}, @player, 0)
    {_caster, actions, _go} = run_until_go(caster, actions, @player, world)

    [start] =
      for {_, :server_spell_start, bin} <- actions,
          packet = SpellPacketDecode.start(bin),
          packet.spell4_id == @damage,
          do: packet

    assert start.primary_target_id == foe.guid

    assert [
             %{unit_id: 0x2000_0001, flags: 0x1, position: own},
             %{unit_id: 0x4000_0001, flags: 0x2, position: at}
           ] =
             start.initial_positions

    assert close?(own, @pos)
    assert close?(at, foe.position)
  end

  test "the Damage's Go draws its target rows on the foe and names it where it now stands" do
    foe = creature({120.0, 0.0, 100.0})
    moved = %{foe | position: {121.0, 0.0, 102.0}}

    request = %{
      spell4_id: @damage,
      user_initiated: false,
      target_id: foe.guid,
      target_position: foe.position
    }

    {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)
    {_caster, _actions, go} = run_until_go(caster, actions, @player, world([moved]))

    assert [
             %{unit_id: 0x2000_0001, flags: 0x1},
             %{unit_id: 0x4000_0001, flags: 0x2, position: at}
           ] =
             go.initial_positions

    assert at == moved.position

    rows = target_rows(@damage)
    placed = for t <- go.telegraphs, t.telegraph_id in rows, do: t.position
    assert placed != []
    assert Enum.all?(placed, &close?(&1, moved.position))

    assert Enum.any?(go.targets, &(&1.unit_id == foe.guid))
  end

  test "a player's own cast is unchanged: the caster alone, as primary target in the start" do
    {_caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @damage, target_id: 0x4000_0001}, @player, 0)

    [bin] = for {_, :server_spell_start, bin} <- actions, do: bin
    assert [%{unit_id: 0x2000_0001, flags: 0x2}] = SpellPacketDecode.start(bin).initial_positions
  end

  test "a tap at no foe still fires its Damage at the circle's point, at a field unit placed there" do
    world = world([])

    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @tap}, @player, 0)
    {caster, actions, _go} = run_until_go(caster, actions, @player, world)

    # The unit is placed with the tap; the Damage is cast at it a moment later, so the client
    # has the unit before the shot names it.
    assert [{:spawn_field_unit, field}] = for({:spawn_field_unit, _} = a <- actions, do: a)
    assert close?(field.position, tap_point())

    refute Enum.any?(actions, fn
             {_, :server_spell_start, bin} -> SpellPacketDecode.start(bin).spell4_id == @damage
             _ -> false
           end)

    assert [{:delayed_cast, lead, request}] = for({:delayed_cast, _, _} = a <- actions, do: a)
    assert lead >= 100

    {caster, actions} = Caster.cast(caster, request, @player, lead)
    refute Enum.any?(actions, &match?({:spawn_field_unit, _}, &1))

    [bin] =
      for {_, :server_spell_start, bin} <- actions,
          SpellPacketDecode.start(bin).spell4_id == @damage,
          do: bin

    start = SpellPacketDecode.start(bin)
    assert start.primary_target_id == field.guid

    assert [%{unit_id: 0x2000_0001, flags: 0x1}, %{unit_id: guid, flags: 0x2, position: at}] =
             start.initial_positions

    assert guid == field.guid
    assert close?(at, field.position)

    # The Damage's Go draws its target rows at the point; its Finish takes the unit away.
    {caster, actions, go} = run_until_go(caster, actions, @player, world, 1_000)
    placed = for t <- go.telegraphs, t.telegraph_id in target_rows(@damage), do: t.position
    assert placed != [] and Enum.all?(placed, &close?(&1, field.position))

    gone = drain(caster, actions, world, 2_000)
    assert {:despawn_field_unit, field.guid} in gone
  end

  test "the Surged Tap 1, whose other Proxy row casts on the caster, still fires at the point" do
    # 76834 proxies its Damage (76838) at telegraph targets and 82409 at the caster.
    # Under Spell Surge (its buff 47439) with Spell Power (vital 9) to spend.
    surged =
      @player |> Map.put(:auras, [47439]) |> Map.put(:vitals, %{9 => 100.0}) |> Map.put(:class, 7)

    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 76_834}, surged, 0)
    {_caster, actions, _go} = run_until_go(caster, actions, surged, world([]))

    assert [{:spawn_field_unit, field}] = for({:spawn_field_unit, _} = a <- actions, do: a)

    assert Enum.any?(actions, fn
             {:delayed_cast, _, %{spell4_id: 76_838, target_id: guid}} -> guid == field.guid
             _ -> false
           end)
  end

  # Bio Shell (41341), Pyrokinetic Flame (36821), Mortar Strike (41543), Unstable Anomaly (34669)
  # and Unsteady Miasma (41484) draw a lane and a circle at its far end (rows 9606, 25 m; 12293,
  # 35 m; 2874, 25 m; 9611, 30 m; 10955, 25 m): cast at no foe, their AoE goes there.
  for {name, spell4, row, child, unit} <- [
        {"Bio Shell", 41_341, 9606, 41_343, 2},
        {"Pyrokinetic Flame", 36_821, 12_293, 43_973, 3},
        {"Mortar Strike", 41_543, 2874, 41_457, 2},
        {"Unstable Anomaly", 34_669, 9611, 35_272, 2},
        {"Unsteady Miasma", 41_484, 10_955, 41_491, 2}
      ] do
    test "#{name} cast at no foe places its AoE at the end of its path" do
      # Enough of every vital for the cast's cost (Pyrokinetic Flame spends Focus).
      unit = Map.merge(@player, %{class: unquote(unit), vitals: Map.new(0..30, &{&1, 1_000.0})})
      {:ok, spell} = Store.get(:spells, unquote(spell4))

      far =
        spell
        |> Caster.telegraphs(unit)
        |> Enum.find(&(&1.telegraph_damage.id == unquote(row)))
        |> Map.fetch!(:position)

      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: unquote(spell4)}, unit, 0)
      {caster, actions, cast_go} = run_until_go(caster, actions, unit, world([]))

      assert [{:spawn_field_unit, field}] = for({:spawn_field_unit, _} = a <- actions, do: a)
      assert close?(field.position, far)

      # The cast's own Go lists the field unit as a telegraph target (0x4), as it would a foe it
      # hit, so its telegraph-target visuals play there (Pyrokinetic Flame's ground fire, 33228).
      assert [%{flags: 0x4}] = for(t <- cast_go.targets, t.unit_id == field.guid, do: t)

      # Only the AoE goes there; Pyrokinetic Flame's Focus point (30900) is for a foe hit.
      assert [%{spell4_id: unquote(child), target_id: guid}] =
               for({:delayed_cast, _, request} <- actions, do: request)

      assert guid == field.guid

      # The AoE's Go lists the field unit as its target (0x2 primary, 0x4 target), so the client
      # plays the AoE's target visuals there: Pyrokinetic Flame's flames, whose periodic damage
      # has no effect in the Go.
      [request] = for {:delayed_cast, _, request} <- actions, do: request
      {caster, actions} = Caster.cast(caster, request, unit, 100)
      {_caster, _actions, go} = run_until_go(caster, actions, unit, world([]), 100)

      assert [%{flags: flags}] = for(t <- go.targets, t.unit_id == field.guid, do: t)
      assert band(flags, 0x6) == 0x6
    end
  end

  # Telekinetic Storm (32814) proxies its Hit (43248) onto the caster; the Hit's lane (row 3646, 34 m
  # from 1 m ahead) has no circle at its end, and its Proxy rows pick the storm by the Psi Points
  # spent (emmValue 0 to 4: 32828 to 32834). Cast at no foe, the storm for the points spent goes to
  # the lane's end, 35 m ahead.
  test "Telekinetic Storm's Hit at no foe places one storm at the end of its lane" do
    unit = Map.merge(@player, %{class: 3, vitals: Map.new(0..30, &{&1, 1_000.0})})

    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 43_248}, unit, 0)
    {_caster, actions, _go} = run_until_go(caster, actions, unit, world([]))

    assert [{:spawn_field_unit, field}] = for({:spawn_field_unit, _} = a <- actions, do: a)
    {x, _, z} = field.position
    {px, _, pz} = @pos
    assert abs(:math.sqrt((x - px) ** 2 + (z - pz) ** 2) - 35.0) < 0.01

    assert [%{target_id: guid} = storm] = for({:delayed_cast, _, request} <- actions, do: request)
    assert guid == field.guid
    assert Map.get(storm, :spell4_id) in [32_828, 32_831, 32_832, 32_833, 32_834]
  end

  test "a tap that hits a foe places no field unit" do
    foe = creature(tap_point())
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @tap}, @player, 0)
    {_caster, actions, _go} = run_until_go(caster, actions, @player, world([foe]))
    refute Enum.any?(actions, &match?({:spawn_field_unit, _}, &1))
  end

  # Runs every scheduled execution until none is left, collecting the actions.
  defp drain(caster, actions, world, now, acc \\ []) do
    case Enum.find(actions, &match?({:schedule, _, _}, &1)) do
      {:schedule, delay, id} ->
        {caster, next} = Caster.execute(caster, id, @player, now + delay, world)
        drain(caster, next, world, now + delay, acc ++ next)

      nil ->
        acc
    end
  end
end
