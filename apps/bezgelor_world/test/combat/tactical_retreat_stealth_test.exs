defmodule BezgelorWorld.Combat.TacticalRetreatStealthTest do
  @moduledoc """
  Player report 2614: Tactical Retreat (Spell4Base 23281) takes the Stalker out of stealth when
  its short buff ends.

  Tier 1 (38912) proxies three spells: "Stalker - Tactical Retreat" 38913 at 250 ms (a 2 s
  Stealth row), "Stealth - Stalker - On" 38784 at 2000 ms, and the threat drop 34298. The Stealth
  On row (Spell4Effects 180893) carries the caster prerequisite 30001 in dataBits06: SpellObj
  group 512 Equal, a group of 38913 (Spell4GroupList 1275). It holds only once 38913 is on the
  Stalker, so the stealth that lasts is cast only while the short one is still up.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.PlayerAuras

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @tactical_retreat 23281
  @short_buff 38913
  @stealth_on 38784
  @player_id 10

  defp spells(zone, player),
    do:
      zone_state(zone).player_info[player]
      |> Map.get(:auras, %{})
      |> Map.values()
      |> MapSet.new(& &1.spell4_id)

  test "the Stalker stays in stealth after Tactical Retreat's short buff ends" do
    {zone, _world} = start_zone()

    player =
      enter_player(zone, @player_id, class: 5, level: 15, position: @pos, health: 1_000_000)

    cast(zone, player, @tactical_retreat)

    eventually(
      fn -> @short_buff in spells(zone, player) end,
      3_000,
      "Tactical Retreat's short stealth never applied"
    )

    # 38913 lasts 2 s from 250 ms (or gives way to Stealth On, of its stack group 173). Once it is
    # gone, the Stealth On it gated holds the stealth.
    eventually(
      fn -> @short_buff not in spells(zone, player) end,
      5_000,
      "Tactical Retreat's short stealth never ended"
    )

    assert @stealth_on in spells(zone, player)
    assert PlayerAuras.stealthed?(zone_state(zone).player_info[player])
  end
end
