defmodule BezgelorWorld.Spell.ChannelCancelTest do
  @moduledoc """
  Pressing another ability ends a player's running channel (report 995). Designed rule;
  see `BezgelorWorld.Spell.Caster` and docs/design/designed-values.md.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  # Meditate's channel (Channeled, five pulses 1000 ms apart); Voidspring's field
  # (ChanneledField, a placed field the player does not stand channeling).
  @meditate 32_818
  @voidspring_field 39_261
  # Warrior: Kick (global cooldown enum 3), Relentless Strikes (enum 0), the default
  # attack Sword Strike (enum 2).
  @kick 38_017
  @relentless_strikes 18_309
  @sword_strike 55_543

  @unit %{guid: 0x2000_0001, type: :player, position: {1.0, 2.0, 3.0}, rotation: {1.5, 0.0, 0.0}}

  defp channel(spell4_id \\ @meditate, unit \\ @unit) do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id}, unit, 0)
    {:schedule, _delay, id} = List.keyfind(actions, :schedule, 0)
    {caster, id}
  end

  defp channel_base(base) do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: base}, @unit, 0)
    {:schedule, _delay, id} = List.keyfind(actions, :schedule, 0)
    {caster, id}
  end

  defp interrupted?(actions), do: List.keymember?(actions, :server_spell_interrupted1, 1)

  test "another ability's press ends the channel, which pulses no more" do
    {caster, id} = channel()

    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 2_000)

    assert interrupted?(actions)
    refute Map.has_key?(caster.pending, id)
    # The new ability starts as usual.
    assert List.keymember?(actions, :server_spell_start, 1)
    assert {_caster, []} = Caster.execute(caster, id, @unit, 3_000)
  end

  test "an ability off the global cooldown ends it too" do
    {caster, id} = channel()
    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @kick}, @unit, 2_000)
    assert interrupted?(actions)
    refute Map.has_key?(caster.pending, id)
  end

  # Medic: Discharge (Channeled, Spell4 propertyFlags 0x40) and Atomize (propertyFlags 0x10, global
  # cooldown enum 3). The client lets Atomize be cast while another cast runs (0x1403afb10), and
  # on retail it left Discharge pulsing (report 1992). Atomize's casting row (Spell4Casting 41496)
  # asks for its Fluff 54913 (prerequisite 22952, UnderSpell), which a Multi-Hit gives.
  @discharge 38_201
  @atomize 25_692
  @atomize_fluff 54_913

  test "an ability the client lets be cast while casting leaves the channel running" do
    {caster, id} = channel_base(@discharge)
    unit = Map.put(@unit, :auras, [@atomize_fluff])

    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @atomize}, unit, 500)

    refute interrupted?(actions)
    assert Map.has_key?(caster.pending, id)
    # Atomize goes off.
    assert List.keymember?(actions, :server_spell_start, 1)
  end

  test "a press that is refused leaves the channel running" do
    # Kick has run and is cooling down.
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)
    {:schedule, _delay, kicked} = List.keyfind(actions, :schedule, 0)
    {caster, _} = Caster.execute(caster, kicked, @unit, 0)
    {caster, actions} = Caster.cast(caster, %{spell4_id: @meditate}, @unit, 100)
    {:schedule, _delay, id} = List.keyfind(actions, :schedule, 0)

    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @kick}, @unit, 2_000)

    refute interrupted?(actions)
    assert Map.has_key?(caster.pending, id)
  end

  test "the channel goes on while the press waits behind the global cooldown, and ends when it fires" do
    {caster, id} = channel()

    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 100)
    assert [{:schedule_queued, _delay, gcd}] = actions
    assert Map.has_key?(caster.pending, id)

    {caster, actions} = Caster.cast_queued(caster, gcd, @unit, 2_000)
    assert interrupted?(actions)
    refute Map.has_key?(caster.pending, id)
  end

  test "the default attack, which the client keeps resending, does not end it" do
    {caster, id} = channel()
    {caster, actions} = Caster.cast(caster, %{spell4_id: @sword_strike}, @unit, 2_000)
    refute interrupted?(actions)
    assert Map.has_key?(caster.pending, id)
  end

  test "casts the player did not press leave it: proxies, held-key repeats, item uses" do
    for extra <- [%{user_initiated: false}, %{held_resend: true}, %{item_use: %{guid: 1, item_id: 1}}] do
      {caster, id} = channel()
      request = Map.merge(%{spell4_base_id: @relentless_strikes}, extra)
      {caster, actions} = Caster.cast(caster, request, @unit, 2_000)
      refute interrupted?(actions), inspect(extra)
      assert Map.has_key?(caster.pending, id), inspect(extra)
    end
  end

  test "a placed field (ChanneledField) is not ended" do
    {caster, id} = channel(@voidspring_field)
    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 2_000)
    refute interrupted?(actions)
    assert Map.has_key?(caster.pending, id)
  end

  test "a creature's channel is not ended by its next cast" do
    creature = %{@unit | type: :creature}
    {caster, id} = channel(@meditate, creature)
    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, creature, 2_000)
    refute interrupted?(actions)
    assert Map.has_key?(caster.pending, id)
  end
end
