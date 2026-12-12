defmodule BezgelorWorld.Script.SpellRowsTest do
  @moduledoc """
  The client's values an encounter script reads instead of writing them down (Protogames Academy's
  first room: Invulnotron, Gromka and Iruki), checked against the rows as read by hand from the tables.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.SpellRows

  test "cast lengths: a cast bar, and a Multiphase spell's phases" do
    assert SpellRows.cast_ms(76_164) == 30_000
    assert SpellRows.cast_ms(76_201) == 35_000
    assert SpellRows.cast_ms(76_300) == 15_000
    assert SpellRows.cast_ms(76_328) == 10_000
    # Gromka's Teleport: phases of 0, 700, 500 and 50 ms
    assert SpellRows.cast_ms(76_206) == 1_250
  end

  test "when a cast proxies a spell: its Proxy row's phase" do
    # Invulnotron's Tether cast: Shielded in its second phase (0.5 s), the Tether in its third (0.5 + 1.35 s)
    assert SpellRows.proxy_ms(76_109, 76_103) == 500
    assert SpellRows.proxy_ms(76_109, 76_110) == 1_850
    assert SpellRows.proxy_ms(76_111, 76_112) == 1_600
    # the Basic cast shields at once
    assert SpellRows.proxy_ms(76_164, 76_103) == 0
    # every cast resets the group's cooldowns as it begins
    assert SpellRows.proxy_ms(76_164, 76_329) == 0

    # Iruki's Meteor Fire: the selection proxies the circle at 0.7 s, the circle the field at 5 s, the field its ground at 2.5 s
    assert SpellRows.proxy_ms(76_268, 76_269) == 700
    assert SpellRows.proxy_ms(76_269, 76_271) == 5_000
    assert SpellRows.proxy_ms(76_271, 76_278) == 2_500
  end

  test "throws: the ForcedMove of the first or the last phase" do
    assert SpellRows.throw(76_109, :start) == %{by_m: 20.0, ms: 1_500, height_m: 10.0}
    assert SpellRows.throw(76_109, :finish) == %{by_m: 20.0, ms: 1_500, height_m: 10.0}
    # the Basic cast throws only as it completes
    assert SpellRows.throw(76_164, :start) == nil
    assert SpellRows.throw(76_164, :finish) == %{by_m: 20.0, ms: 1_500, height_m: 10.0}
    # Gromka's and Iruki's casts throw nobody
    assert SpellRows.throw(76_201, :finish) == nil
    assert SpellRows.throw(76_300, :start) == nil
  end

  test "a completed Shield and Destroy deals half the target's maximum health; Annihilate twice of it" do
    for spell <- [76_164, 76_109, 76_111, 87_035, 76_201, 76_300],
        do: assert(SpellRows.max_health_share(spell) == 0.5)

    assert SpellRows.max_health_share(76_328) == 2.0
  end

  test "the shields' interrupt armor, and when it comes" do
    assert SpellRows.interrupt_armor(76_103) == %{armor: 3, delay_ms: 1_000}
    assert SpellRows.interrupt_armor(76_202) == %{armor: 3, delay_ms: 0}
    assert SpellRows.interrupt_armor(76_301) == %{armor: 2, delay_ms: 0}
  end

  test "Annihilate keeps Iruki from harm for 9.5 s" do
    assert SpellRows.caster_modifier_ms(76_328) == 9_500
  end

  test "rows of a difficulty: the totems' spin" do
    assert [normal] = SpellRows.rows(76_211, 3, 0)
    assert normal.dataBits03 == 180_000
    assert SpellRows.float(normal.dataBits08) == 3.0
    assert [veteran] = SpellRows.rows(76_211, 3, 1)
    assert veteran.dataBits03 == 60_000
  end

  test "Meteor Fire's ground: how long it lasts, how often it hurts, what it proxies" do
    assert SpellRows.proxied(76_268) == [76_269]
    assert 76_278 in SpellRows.proxied(76_271)
    assert SpellRows.duration_ms(76_278) == 20_000
    assert SpellRows.tick_ms(76_278, 76_532) == 1_000
    assert SpellRows.tick_ms(76_278, 1) == nil
  end
end
