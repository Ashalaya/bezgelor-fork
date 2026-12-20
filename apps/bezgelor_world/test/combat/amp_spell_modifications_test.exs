defmodule BezgelorWorld.Combat.AmpSpellModificationsTest do
  @moduledoc """
  A ModifySpell AMP in a real zone instance (`Spell.SpellModifications`, #2590): the Stalker's
  "Suit Power costs are reduced by 2%" (AMP 852, augment 59386, row 148031 on group 327). Nano
  Field's first press (39180) costs 20 Suit Power; with the AMP it costs 19.6.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @stalker 5
  @suit_power_amp 852
  @nano_field 23_523
  @suit_power 8

  setup do
    packet_log()
    {zone, _world_id} = start_zone()
    {:ok, zone: zone}
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)
  defp info(zone, guid), do: zone_state(zone).player_info[guid]

  defp stalker(zone, character_id, amp) do
    base = %{ActionSets.empty_set() | slots: %{0 => @nano_field}}
    :ok = Persistence.save(character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})
    on_exit(fn -> Persistence.reset(character_id) end)
    guid = enter_player(zone, character_id, class: @stalker, level: 50)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(GenServer.whereis(via(zone)), {:spec_auras, guid, [], [augment]})

      eventually(
        fn ->
          Enum.any?(
            Map.values(Map.get(info(zone, guid), :auras) || %{}),
            &(&1.spell4_id == augment and is_map(&1[:spell_mod]))
          )
        end,
        5_000,
        "AMP #{amp}'s augment #{augment} never put its spell modification on the player"
      )
    end

    :sys.replace_state(via(zone), fn state ->
      state
      |> put_in([:player_info, guid, :vitals, @suit_power], 40)
      |> put_in([:player_info, guid, :properties, Vital.regen_property(@suit_power)], 0.0)
    end)

    guid
  end

  test "with the AMP the first Nano Field press costs 19.6 Suit Power", %{zone: zone} do
    guid = stalker(zone, 77_481, @suit_power_amp)
    cast(zone, guid, @nano_field)

    eventually(
      fn -> abs(info(zone, guid).vitals[@suit_power] - 20.4) < 0.01 end,
      3_000,
      "Suit Power after the press: #{inspect(info(zone, guid).vitals[@suit_power])}, expected 20.4"
    )
  end

  test "without the AMP it costs 20", %{zone: zone} do
    guid = stalker(zone, 77_482, nil)
    cast(zone, guid, @nano_field)
    eventually(fn -> info(zone, guid).vitals[@suit_power] == 20 end, 3_000, "Suit Power did not drop to 20")
  end
end
