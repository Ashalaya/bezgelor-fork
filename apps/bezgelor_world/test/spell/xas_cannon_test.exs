defmodule BezgelorWorld.Spell.XasCannonTest do
  @moduledoc """
  The XAS Retrofitted Cannon (Creature2 37346, Rockridge Hollow; GitHub #935): its activate spell
  40526 "q7618 BASE - entering cannon" is cast by the player on the cannon. Its CCState row 90878
  (targetFlags 1, state 12 Disable, 7.5 s) holds the player in the cannon for the countdown. The
  server dropped it: a CCState row landed only on a hostile target or on a creature's own self, so
  the player's ServerSpellGo listed the disguise, the action bar, the property modifier and the two
  launch moves, but not the Disable, and the client never held the player in the cannon.

  A CCState row aimed at its caster alone (475 rows of the client table) lands on a player caster
  as well; `:player_self_cc` false restores the hostile-target rule.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @spell 40_526
  @cc_row 90_878
  @cannon_pos {3706.188, -927.624, -3326.493}

  defp player do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {3706.0, -927.6, -3329.0},
      rotation: {-1.5708, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 16,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }
  end

  defp cannon do
    %{
      guid: 0x4000_0001,
      type: :creature,
      creature_id: 37_346,
      entity_type: 10,
      position: @cannon_pos,
      rotation: {2.5656, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 219,
      level: 1,
      health: 100,
      max_health: 100,
      alive?: true
    }
  end

  # The player presses the cannon's activate spell; returns the Spell4Effects ids its ServerSpellGo
  # lists for the player.
  defp listed_for_player do
    {player, cannon} = {player(), cannon()}

    world = %{
      units_near: fn _p, _r -> [player, cannon] end,
      unit: fn g -> Enum.find([player, cannon], &(&1.guid == g)) end,
      random: fn lo, hi -> div(lo + hi, 2) end
    }

    request = %{spell4_id: @spell, client_cast_id: 7, target_id: cannon.guid}
    {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    {_state, executed} = Caster.execute(state, cast_id, player, 4_000, world)

    [go] = for {_to, :server_spell_go, bin} <- executed, do: Decode.go(bin)
    [own] = Enum.filter(go.targets, &(&1.unit_id == player.guid))
    Enum.map(own.effects, & &1.spell4_effect_id)
  end

  defp with_switch(value) do
    previous = Application.get_env(:bezgelor_world, :player_self_cc)
    Application.put_env(:bezgelor_world, :player_self_cc, value)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:bezgelor_world, :player_self_cc),
        else: Application.put_env(:bezgelor_world, :player_self_cc, previous)
    end)
  end

  test "the cannon's Disable row is in the player's ServerSpellGo, with the launch moves" do
    listed = listed_for_player()
    assert @cc_row in listed
    # the disguise, the action bar set, the property modifier and both ForcedMove rows
    assert [90_879, 90_885, 90_886, 108_600, 108_601] -- listed == []
  end

  test "the row is Disable (state 12) for 7.5 s, aimed at the caster alone" do
    row = Enum.find(BezgelorData.Store.get_spell4_effects(@spell), &(&1.id == @cc_row))
    assert %{effectType: 4, targetFlags: 1, dataBits00: 12, durationTime: 7_500} = row
  end

  # Runs every caster-only CCState row of `spell4_id` on a player caster; returns {listed ids, auras}.
  defp self_rows(spell4_id) do
    player = player()
    t = %{flags: 1, unit: player, effects: []}

    rows =
      for %{effectType: 4, targetFlags: 1} = row <-
            BezgelorData.Store.get_spell4_effects(spell4_id),
          do: row

    assert rows != []

    Enum.reduce(rows, {[], []}, fn row, {ids, auras} ->
      {[t2], actions, _} =
        AuraEffects.apply(row, row.id, t, 0, %{id: spell4_id}, player, {[t], [], []})

      {ids ++ Enum.map(t2.effects, & &1.entry.id),
       auras ++ for({:apply_aura, _, a} <- actions, do: a)}
    end)
  end

  test "a class ability's own row is not listed: Savage Strike 57248 (Grounded 1.2 s)" do
    assert {[], []} = self_rows(57_248)
  end

  test "an action bar set's own row is not listed: Gourd 76228 (Disable 60 s)" do
    assert {[], []} = self_rows(76_228)
  end

  test "an until-removed row of a unit's activate spell is not listed: Indecision 32826 (Disorient, no duration)" do
    assert BezgelorWorld.Spell.AuraEffects.activate_spell?(32_826)
    assert {[], []} = self_rows(32_826)
  end

  test "the cannon's Disable on the player is an aura of 7.5 s" do
    assert {_, [aura]} = self_rows(@spell)
    assert aura.cc_state == 12
    assert aura.duration == 7_500

    {auras, _} = Auras.add(Auras.new(), aura, 0)
    {auras, []} = Auras.expire(auras, 7_499)
    assert map_size(auras) == 1
    {auras, [{:removed, _, :expired}]} = Auras.expire(auras, 7_500)
    assert auras == %{}
  end

  test "a unit's activate spells include the cannon's, not Savage Strike or the gourd" do
    assert AuraEffects.activate_spell?(@spell)
    refute AuraEffects.activate_spell?(57_248)
    refute AuraEffects.activate_spell?(76_228)
  end

  test "with :player_self_cc off the row stays out, as before" do
    with_switch(false)
    refute @cc_row in listed_for_player()
  end

  # The activate spell run to its Go; returns the actions the cast hands the zone.
  defp executed_actions do
    {player, cannon} = {player(), cannon()}

    world = %{
      units_near: fn _p, _r -> [player, cannon] end,
      unit: fn g -> Enum.find([player, cannon], &(&1.guid == g)) end,
      random: fn lo, hi -> div(lo + hi, 2) end
    }

    request = %{spell4_id: @spell, client_cast_id: 7, target_id: cannon.guid}
    {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    {_state, executed} = Caster.execute(state, cast_id, player, 4_000, world)
    executed
  end

  # The actions of the timed impacts (the ForcedMove rows land at their delayTime).
  defp launch_actions do
    for {:impact, _ms, _target, landed, _blocked} <- executed_actions(), action <- landed, do: action
  end

  # The launch (ForcedMove 108600: kind 3 forward, delayTime 7000, 4000 ms, a 70 m arc) comes
  # while the Disable (90878, 100 ms to 7600 ms) holds the player, and the player's own client
  # does not make the jump of a held unit (dev log of the client test of 2026-12-10: no
  # movement of the player from the countdown to the end of the Disable, the launch visual
  # alone). The zone flies the player itself, when the row is due.
  test "the launch is a flight the zone gives the held player at the row's delay, along the CANNON's facing" do
    actions = launch_actions()
    player = player()
    cannon = cannon()
    {yaw, _, _} = cannon.rotation
    refute yaw == elem(player.rotation, 0)

    # Not where the player faces (client test 2026-12-10, build 4b688530c: fired the player's way):
    # the activated unit's facing, from the player's place, as far as the row's 200 m (dataBits01);
    # the zone picks the landing (`Spell.LaunchLanding`).
    assert [{:carry_unit, guid, launch, %{ms: 4_000, height: 70.0}}] =
             for({:carry_unit, _, _, _} = a <- actions, do: a)

    assert guid == player.guid
    assert %{from: from, yaw: ^yaw, distance: 200.0, unit: 37_346} = launch
    assert from == player.position
  end

  # The move waits for the row's delay (`{:impact, ms, ...}`): at the cast nothing carries the player.
  test "the flight is timed at the row's 7000 ms, and nothing moves the player at the cast" do
    executed = executed_actions()
    assert [{:impact, 7_000, _, _, _}] = Enum.filter(executed, &match?({:impact, 7_000, _, _, _}, &1))
    refute Enum.any?(executed, &match?({:carry_unit, _, _, _}, &1))
    refute Enum.any?(executed, &match?({:forced_move, 0x2000_0001, _}, &1))
  end

  test "with :player_self_cc off the player is not held, and the launch is the client's own again" do
    with_switch(false)
    assert [] == for({:carry_unit, _, _, _} = a <- launch_actions(), do: a)
  end
end
