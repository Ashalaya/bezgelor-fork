defmodule BezgelorWorld.Spell.OwnAuraRemovalTest do
  @moduledoc """
  A spell whose SpellForceRemove row (type 80) names the spell itself, its Spell4Base or its group: the row
  takes what an earlier cast left on the unit, and leaves what this cast has just put there. An Experience
  Station's spell (25859) gives its bonus in one row and removes Spell4Base 12446, its own, in the next, so
  the bonus went in the moment it came.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties}

  @force_remove 80
  @until_removed 0x2
  @selectors %{1 => :spell_group, 2 => :spell4, 3 => :spell4_base}

  @exp_station 25_859
  # A Stalker's ability and an item whose rows name another spell than their own.
  @tactical_retreat_cancel 38_914
  @tactical_retreat 23_282
  @eldan_deconstructor 83_581
  @deconstructor_charge 83_580

  @me 0x2000_0001
  @other 0x2000_0002

  defp player(guid) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 3000,
      max_health: 3000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      class: 1,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      world_id: 426,
      world_zone_id: 35
    }
  end

  defp world do
    units = [player(@me), player(@other)]

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # One cast of `spell4_id` by `caster` on `@me`, run to its end: its actions on the auras of `@me`, in the
  # order the zone does them.
  defp cast(auras, spell4_id, caster \\ @me, now \\ 1_000) do
    request = %{spell4_id: spell4_id, target_id: @me, user_initiated: false}
    {state, actions} = Caster.cast(Caster.new(), request, player(caster), now, world())
    run(auras, state, player(caster), actions, now, 20)
  end

  defp run(auras, _state, _unit, [], _now, _left), do: auras

  defp run(auras, state, unit, [action | rest], now, left) do
    case action do
      {:schedule, delay, id} when left > 0 ->
        {state, more} = Caster.execute(state, id, unit, now + delay, world())
        run(auras, state, unit, more ++ rest, now, left - 1)

      {:apply_aura, @me, aura} ->
        {auras, _events} = Auras.add(auras, aura, now)
        run(auras, state, unit, rest, now, left)

      {:remove_auras, @me, selector, reason, opts} ->
        {auras, _events} = Auras.remove(auras, selector, reason, opts)
        run(auras, state, unit, rest, now, left)

      _ ->
        run(auras, state, unit, rest, now, left)
    end
  end

  defp rows_on(auras, spell4_id),
    do:
      auras
      |> Map.values()
      |> Enum.filter(&(&1.spell4_id == spell4_id))
      |> Enum.map(& &1.effect_id)
      |> Enum.sort()

  defp casters_of(auras), do: auras |> Map.values() |> Enum.map(& &1.caster_guid) |> Enum.uniq()

  # The casts of `spell4_id` the auras are from (a spell it casts in turn has its own).
  defp casts_of(auras, spell4_id),
    do: for({_id, %{spell4_id: ^spell4_id} = aura} <- auras, uniq: true, do: aura.cast_key)

  # The spells with a type 80 row that names them, behind a row that lasts.
  defp own_removers, do: Enum.uniq(Enum.map(own_removal_rows(), & &1.spellId))

  defp own_removal_rows do
    for row <- Store.list(:spell4_effects),
        Map.get(row, :effectType) == @force_remove,
        kind = @selectors[Map.get(row, :dataBits00)],
        Auras.selector({kind, Map.get(row, :dataBits01, 0)}).(%{spell4_id: row.spellId}),
        lasting_before?(row),
        do: row
  end

  defp lasting_before?(remover) do
    remover.spellId
    |> Store.get_spell4_effects()
    |> Enum.take_while(&(&1.id != remover.id))
    |> Enum.any?(
      &((Map.get(&1, :durationTime) || 0) > 0 or
          Bitwise.band(Map.get(&1, :flags) || 0, @until_removed) != 0)
    )
  end

  test "the Experience Station's bonus stays when its spell is cast, and one cast later there is still one" do
    auras = cast(%{}, @exp_station)
    assert [%{reward_bonus: {1, bonus}, duration: 600_000}] = Map.values(auras)
    assert_in_delta bonus, 0.1, 1.0e-6

    again = cast(auras, @exp_station, @me, 31_000)
    assert [%{reward_bonus: {1, _}, expires_at: 631_000}] = Map.values(again)
    assert casts_of(again, @exp_station) != casts_of(auras, @exp_station)
  end

  test "every spell that removes itself keeps what it gives, once, however often it is cast" do
    spells = own_removers()
    assert length(spells) > 100

    given =
      for spell <- spells,
          auras = cast(%{}, spell),
          rows_on(auras, spell) != [],
          do: {spell, auras}

    # (Not every one gives a player something the server keeps: a row for a creature, a look.)
    assert length(given) > 80
    assert @exp_station in Enum.map(given, &elem(&1, 0))

    for {spell, auras} <- given do
      again = cast(auras, spell, @me, 5_000)
      assert {spell, rows_on(again, spell)} == {spell, rows_on(auras, spell)}
      assert {spell, length(casts_of(again, spell))} == {spell, 1}
      assert {spell, casts_of(again, spell) == casts_of(auras, spell)} == {spell, false}
    end
  end

  test "another caster's cast takes the place of the first one's, unless its row is for the caster alone" do
    for_caster = for row <- own_removal_rows(), row.targetFlags == 1, uniq: true, do: row.spellId

    landing =
      for spell <- own_removers(), rows_on(cast(%{}, spell, @other), spell) != [], do: spell

    assert Enum.any?(landing, &(&1 not in for_caster))

    for spell <- landing do
      both = %{} |> cast(spell, @me) |> cast(spell, @other, 5_000)
      expected = if spell in for_caster, do: [@me, @other], else: [@other]
      assert {spell, Enum.sort(casters_of(both))} == {spell, expected}
    end

    # The two it is so for: a station's reputation bonus and the Life Mote. Each clears its caster's own.
    assert Enum.sort(for spell <- landing, spell in for_caster, do: spell) == [36_468, 44_302]
  end

  test "a class ability and an item that remove another spell's aura do it as before" do
    for {spell, kind, named, removed} <- [
          {@tactical_retreat_cancel, :spell4_base, @tactical_retreat,
           spell_of_base(@tactical_retreat)},
          {@eldan_deconstructor, :spell4, @deconstructor_charge, @deconstructor_charge}
        ] do
      refute Auras.selector({kind, named}).(%{spell4_id: spell})
      {before, _} = Auras.add(%{}, aura(removed), 0)
      assert rows_on(before, removed) != []
      assert {spell, rows_on(cast(before, spell), removed)} == {spell, []}
    end

    # The item's own effect is there with and without the other aura.
    {before, _} = Auras.add(%{}, aura(@deconstructor_charge), 0)
    assert [_ | _] = own = rows_on(cast(%{}, @eldan_deconstructor), @eldan_deconstructor)
    assert rows_on(cast(before, @eldan_deconstructor), @eldan_deconstructor) == own
  end

  defp spell_of_base(base),
    do: Enum.find_value(Store.list(:spells), &(&1.base_spell_id == base && &1.id))

  defp aura(spell4_id) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 1,
      spell4_id: spell4_id,
      type: 17,
      cc_state: nil,
      caster_guid: @me,
      cast_id: 1,
      duration: 60_000,
      persistence: []
    }
  end

  test "Auras.remove/4 leaves the auras it is told to keep, also of an application that goes" do
    {auras, _} = Auras.add(%{}, aura(@exp_station), 0)
    {auras, _} = Auras.add(auras, %{aura(@exp_station) | effect_id: 2}, 0)
    [kept | _] = Map.keys(auras)

    {left, events} = Auras.remove(auras, {:spell4, @exp_station}, :removed, keep: [kept])
    assert Map.keys(left) == [kept]
    assert [{:removed, _, :removed}] = events
    assert {%{}, _} = Auras.remove(auras, {:spell4, @exp_station}, :removed)
  end
end
