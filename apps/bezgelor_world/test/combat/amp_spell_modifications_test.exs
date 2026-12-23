defmodule BezgelorWorld.Combat.AmpSpellModificationsTest do
  @moduledoc """
  A ModifySpell AMP in a real zone instance (`Spell.SpellModifications`, #2590): the Stalker's
  Unfair Advantage (AMP 865). Entering stealth casts its buff 60985, whose row 148126 takes 8 off
  the Suit Power cost of the Stalker's attacks (group 327, at least 1) while the Stalker stays
  stealthed (prerequisite 8127). Nano Field's first press (39180) costs 20 Suit Power; under the
  buff it costs 12.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{AuraEffects, Auras, SpellModifications, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @stalker 5
  @nano_field 23_523
  @ruin 38_841
  @suit_power 8
  @unfair_buff 60_985
  @unfair_row 148_126

  setup do
    packet_log()
    {zone, _world_id} = start_zone()
    {:ok, zone: zone}
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)
  defp info(zone, guid), do: zone_state(zone).player_info[guid]

  # The buff's aura as `AuraEffects` builds it (its stealth persistence left out: the test is not stealthed).
  defp unfair_aura(guid) do
    effect = Enum.find(Store.get_spell4_effects(@unfair_buff), &(&1.id == @unfair_row))
    assert AuraEffects.handles?(effect)

    AuraEffects.aura(effect, 1, %{id: @unfair_buff}, %{guid: guid}, %{
      spell_mod: SpellModifications.from_effect(effect)
    })
    |> Map.merge(%{cast_id: 1, persistence: []})
  end

  defp stalker(zone, character_id, buff?) do
    base = %{ActionSets.empty_set() | slots: %{0 => @nano_field}}
    :ok = Persistence.save(character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})
    on_exit(fn -> Persistence.reset(character_id) end)
    guid = enter_player(zone, character_id, class: @stalker, level: 50)

    :sys.replace_state(via(zone), fn state ->
      state =
        state
        |> put_in([:player_info, guid, :vitals, @suit_power], 40)
        |> put_in([:player_info, guid, :properties, Vital.regen_property(@suit_power)], 0.0)

      if buff? do
        update_in(state, [:player_info, guid, :auras], fn auras ->
          {auras, _events} = Auras.add(auras || %{}, unfair_aura(guid), System.monotonic_time(:millisecond))
          auras
        end)
      else
        state
      end
    end)

    guid
  end

  test "the player's unit view carries the buff, and Ruin costs 32 instead of 40", %{zone: zone} do
    guid = stalker(zone, 77_483, true)
    unit = Instance.spell_world(:sys.get_state(via(zone))).unit.(guid)

    assert [%{spell4_id: @unfair_buff}] = unit.spell_mod_auras
    assert [%{vital: @suit_power, amount: amount}] = Vital.costs(@ruin, unit)
    assert_in_delta amount, 32, 0.001
  end

  test "under the buff the first Nano Field press costs 12 Suit Power", %{zone: zone} do
    guid = stalker(zone, 77_481, true)
    cast(zone, guid, @nano_field)

    eventually(
      fn -> abs(info(zone, guid).vitals[@suit_power] - 28) < 0.01 end,
      3_000,
      "Suit Power after the press: #{inspect(info(zone, guid).vitals[@suit_power])}, expected 28"
    )
  end

  test "without the buff it costs 20", %{zone: zone} do
    guid = stalker(zone, 77_482, false)
    cast(zone, guid, @nano_field)
    eventually(fn -> info(zone, guid).vitals[@suit_power] == 20 end, 3_000, "Suit Power did not drop to 20")
  end
end
