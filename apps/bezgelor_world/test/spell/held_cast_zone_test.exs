defmodule BezgelorWorld.Spell.HeldCastZoneTest do
  @moduledoc """
  A held ability key through a zone. The client sends ClientCastSpellContinuous once
  when the key goes down and once when it comes up; the zone repeats the press in
  between (`Zone.Instance`, `:held_cast`), so the ability is cast again as soon as it
  can be. A tap casts once.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  # Relentless Strikes (RapidTap: each press is the next tap, a global cooldown apart).
  @relentless_strikes 18_309
  # Kick (an instant with a 20 s cooldown).
  @kick 38_017
  # [PMOUNT] Summon Spell - Ground Mount - Equivar: 1.5 s cast.
  @equivar 2823

  setup do
    {zone, _world_id} = start_zone()
    guid = enter_player(zone, 81, class: 1, level: 10)
    collect(300)
    {:ok, zone: zone, guid: guid}
  end

  @request %{spell4_base_id: @relentless_strikes, tier: 1, target_id: 0, client_cast_id: 0}

  # The key goes down (a ClientCastSpellContinuous press, `CastSpellHandler`).
  defp key_down(zone, guid), do: Instance.cast_spell(zone, guid, Map.put(@request, :hold, true))
  defp key_up(zone, guid), do: Instance.release_spell(zone, guid, @relentless_strikes)

  defp starts(packets), do: Enum.count(packets, &match?({:server_spell_start, _}, &1))

  # The Spell4Bases of the casts started (ServerSpellStart: uint32 unique id, then the
  # Spell4 id in 18 bits).
  defp started_bases(packets) do
    for {:server_spell_start, data} <- packets do
      {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
      with {:ok, spell4} <- Store.get(:spells, spell4_id), do: Map.get(spell4, :base_spell_id)
    end
  end

  defp held(zone, guid), do: get_in(zone_state(zone).player_info, [guid, :held_cast])
  defp held_bases(zone, guid), do: Enum.map((held(zone, guid) || %{keys: []}).keys, & &1.spell4_base_id)
  defp refusals(packets), do: Enum.count(packets, &match?({:server_spell_cast_result, _}, &1))

  # The ServerSpellStart count of one press (the spell and the spell it proxies).
  defp one_press(zone, guid) do
    Instance.cast_spell(zone, guid, @request)
    n = starts(collect(2_500))
    assert n > 0
    n
  end

  test "a tap casts once", %{zone: zone, guid: guid} do
    one = one_press(zone, guid)

    key_down(zone, guid)
    Process.sleep(60)
    key_up(zone, guid)

    packets = collect(2_500)
    assert starts(packets) == one
    assert refusals(packets) == 0
  end

  test "a held key casts again and again until it is released", %{zone: zone, guid: guid} do
    one = one_press(zone, guid)

    key_down(zone, guid)
    held = collect(3_000)
    assert starts(held) >= 3 * one
    assert refusals(held) == 0

    key_up(zone, guid)
    # Whatever was already under way ends; nothing new starts after the release.
    collect(300)
    assert starts(collect(2_000)) == 0
  end

  # The client keeps a list of held keys (0x1403bd3d0) and sends each one's press and release.
  test "a second held key repeats until its release, then the first goes on", %{zone: zone, guid: guid} do
    one_press(zone, guid)

    key_down(zone, guid)
    collect(600)
    Instance.cast_spell(zone, guid, %{@request | spell4_base_id: @kick} |> Map.put(:hold, true))

    # Kick casts once; its repeats meet its cooldown and say nothing; Relentless Strikes waits.
    packets = collect(1_500)
    assert @kick in started_bases(packets)
    assert refusals(packets) == 0
    refute @relentless_strikes in started_bases(packets)
    assert held_bases(zone, guid) == [@kick, @relentless_strikes]

    # Kick's key comes up while Relentless Strikes' is still down: it goes on.
    Instance.release_spell(zone, guid, @kick)
    assert @relentless_strikes in started_bases(collect(2_000))
    assert held_bases(zone, guid) == [@relentless_strikes]

    key_up(zone, guid)
    assert held(zone, guid) == nil
    collect(300)
    assert starts(collect(1_500)) == 0
  end

  test "turning the hold option off lets go of the key", %{zone: zone, guid: guid} do
    one_press(zone, guid)

    key_down(zone, guid)
    assert starts(collect(1_500)) > 0

    # ClientOptions turning a casting option the hold needs off: the client sends no release.
    Instance.end_held_casts(zone, guid)
    assert held(zone, guid) == nil
    collect(300)
    assert starts(collect(2_000)) == 0
  end

  # Augmented Blade (Warrior): a press turns it on, the next one off (its 1 s cooldown apart).
  @augmented_blade 30_896
  # Its buff (the Proxy the "on" press casts; the "off" press's SpellForceRemove takes it).
  @augmented_blade_buff 79_753

  defp auras(zone, guid),
    do: Enum.map(Instance.spell_state(zone, guid)[:auras] || [], & &1.spell4_id)

  # Kinetic Energy (vital 6, Resource1): Augmented Blade costs some to turn on.
  defp kinetic_energy(zone, guid, amount) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      update_in(state.player_info[guid][:vitals], &Map.put(&1 || %{}, 6, amount))
    end)
  end

  test "a held toggle key turns the ability on once and leaves it on", %{zone: zone, guid: guid} do
    kinetic_energy(zone, guid, 1_000.0)
    blade = %{@request | spell4_base_id: @augmented_blade}
    Instance.cast_spell(zone, guid, Map.put(blade, :hold, true))

    # Held for 2.5 s, past the cooldown twice over: it stays on.
    packets = collect(2_500)
    assert @augmented_blade_buff in auras(zone, guid)
    assert Enum.count(started_bases(packets), &(&1 == @augmented_blade)) == 1
    assert held_bases(zone, guid) == []

    Instance.release_spell(zone, guid, @augmented_blade)
    collect(1_500)
    assert @augmented_blade_buff in auras(zone, guid)

    # A second press turns it off, as before.
    Instance.cast_spell(zone, guid, blade)
    collect(1_000)
    refute @augmented_blade_buff in auras(zone, guid)
  end

  # Every toggle among the class abilities (SpellLevel and the classes' active innates):
  # Augmented Blade, Power Link, Spell Surge and the three Stealths.
  @toggles [30_896, 35_146, 31_213, 30_075, 30_076, 23_164]

  test "the class abilities that are toggles, at every tier, and nothing else" do
    spell4s =
      for class <- 1..7,
          {:ok, entry} <- [Store.get_class(class)],
          id <-
            Enum.map(Store.get_class_spell_levels(class), & &1.spell4Id) ++
              for(
                k <- [
                  :spell4IdInnateAbilityActive00,
                  :spell4IdInnateAbilityActive01,
                  :spell4IdInnateAbilityActive02
                ],
                do: Map.get(entry, k, 0)
              ),
          id > 0,
          {:ok, spell4} <- [Store.get(:spells, id)],
          do: spell4

    bases = spell4s |> Enum.map(& &1.base_spell_id) |> Enum.uniq()
    assert length(bases) > 100

    toggles =
      for base <- bases,
          tier <- 1..9,
          {:ok, _} <- [Store.get_spell4_for_tier(base, tier)],
          uniq: true do
        {base, BezgelorWorld.Spell.Caster.toggle?(%{spell4_base_id: base, tier: tier})}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    # A toggle is one at all its tiers.
    assert Enum.all?(toggles, fn {_base, answers} -> Enum.uniq(answers) |> length() == 1 end)
    assert Enum.sort(for {base, [true | _]} <- toggles, do: base) == Enum.sort(@toggles)
  end

  test "no toggle's held key is repeated", %{zone: zone, guid: guid} do
    for base <- @toggles do
      Instance.cast_spell(zone, guid, %{@request | spell4_base_id: base} |> Map.put(:hold, true))
      assert held_bases(zone, guid) == [], "#{base} is held"
    end

    # A held key of another ability still is.
    key_down(zone, guid)
    assert held_bases(zone, guid) == [@relentless_strikes]
    key_up(zone, guid)
  end

  test "a held key waits for the mount's cast and ends when the player rides", %{zone: zone, guid: guid} do
    one_press(zone, guid)

    key_down(zone, guid)
    collect(400)
    # The mount's button (ClientCastSpell): its 1.5 s cast is not cut short by the repeats.
    Instance.cast_spell(zone, guid, %{spell4_id: @equivar, target_id: 0, client_cast_id: 7})

    eventually(fn -> get_in(zone_state(zone).player_info, [guid, :mount]) end, 4_000, "not mounted")
    collect(300)
    assert held(zone, guid) == nil
    # Nothing is cast from the saddle, and the player stays mounted.
    assert starts(collect(1_500)) == 0
    assert get_in(zone_state(zone).player_info, [guid, :mount])
  end

  # Flak Cannon (Engineer): the press (Spell4Base 25623, 41426) is instant and proxies its
  # channel (41090: 2500 ms, a pulse every 500 ms); the press's global cooldown is 1250 ms.
  @flak_cannon 25_623
  @flak_channel 41_090

  defp flak_channels(zone, guid) do
    caster = get_in(zone_state(zone).player_info, [guid, :caster])
    Enum.count(caster.pending, fn {_id, cast} -> cast.spell4.id == @flak_channel end)
  end

  # #1568, #1506: each repeat after the global cooldown started a second channel beside the first.
  test "a held Flak Cannon key runs one channel at a time", %{zone: zone} do
    engineer = enter_player(zone, 82, class: 2, level: 10)
    collect(300)

    Instance.cast_spell(
      zone,
      engineer,
      %{@request | spell4_base_id: @flak_cannon} |> Map.put(:hold, true)
    )

    # Two and a half channels' time, looked at every 100 ms.
    counts =
      for _ <- 1..60 do
        Process.sleep(100)
        flak_channels(zone, engineer)
      end

    Instance.release_spell(zone, engineer, @flak_cannon)
    assert Enum.max(counts) == 1, inspect(counts)
    # The key went on casting: a channel ran again after the first.
    assert Enum.count(Enum.chunk_by(counts, &(&1 > 0)), &(hd(&1) > 0)) >= 2, inspect(counts)
  end

  # The sprint key (Zone.Mobility's state.key): down after a press, up after letting go.
  defp sprint_key_down?(zone, guid),
    do: get_in(zone_state(zone).player_info, [guid, :mobility, :key]) == true

  test "letting go of the held keys clears the sprint key", %{zone: zone, guid: guid} do
    Instance.mobility(zone, guid, {:move_speed, 1})
    Instance.mobility(zone, guid, {:sprint, true})
    assert sprint_key_down?(zone, guid)

    Instance.end_held_casts(zone, guid)
    refute sprint_key_down?(zone, guid)
  end

  test "a death clears the sprint key", %{zone: zone, guid: guid} do
    Instance.mobility(zone, guid, {:move_speed, 1})
    Instance.mobility(zone, guid, {:sprint, true})
    assert sprint_key_down?(zone, guid)

    assert {:ok, _} = Instance.death_admin(zone, guid, :kill)
    refute sprint_key_down?(zone, guid)
  end
end
