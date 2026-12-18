defmodule BezgelorWorld.Challenges.HearYeHearYeTest do
  @moduledoc """
  GitHub #2367: "Hear Ye, Hear Ye" (challenge 457, Ellevar, the Dominion start) is an Ability
  challenge: it counts casts of its target Spell4 35155, whose Spell4Base 20896 is named "Vigilant
  Bell" and whose progress text reads "Use the Vigilant Bell on Lightreach Commoners around town".
  The report (2830, a level 15 Dominion Medic) says the item in the inventory cannot be used.

  A type-1 challenge hands the player its spell with ServerQuestSpellShortcut, which is what puts
  the challenge's spell button on the challenge tracker (ChallengeTracker.xml's `ListItemSpell`,
  drawn for `ChallengesLib.ChallengeType_Ability` from the shortcut the client holds); its handler
  (`0x1403b9fb0`) files the spell under (spell, reason, source) and fires `AddSpellShortcut`, and
  the tracker's `TSMBar` button casts it with ClientCastObjectiveAbility (0x009D), which names the
  Spell4 id. The shortcut's reason 0 was a path mission, 1 a quest, 2 a quest objective; challenge
  457 has no item, no quest and no quest objective, so before this the spell was never given to the
  player and nothing could advance the challenge.

  1.2.5 sent that shortcut, reason 0 with the challenge id as its source, and it is withdrawn: the
  same handler fires `PlayerPathMissionUpdate` for every reason-0 add or removal with the path
  mission of the source id (`0x140491c60`), which is nil for a challenge id, and the ZoneMap,
  MiniMap, PathTracker and FloatText add-ons index it ("attempt to index local 'pmActivated' (a nil
  value)", ZoneMap.lua:2909) when the challenge starts and when it ends. No shortcut is sent for a
  challenge; the cast stays allowed while the challenge runs.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge

  @hear_ye 457
  @vigilant_bell 35_155
  # Lightreach (Ellevar, world 22): WorldZone 327, the challenge's area.
  @lightreach 327

  @moduletag timeout: 120_000

  defp join(zone) do
    guid =
      enter(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        position: {0.0, 0.0, 0.0},
        character: [level: 15, faction_id: 166]
      )

    # A fresh world (no static spawns): the challenge is unlocked and started as the GM path does,
    # which skips the area and start-location checks, so the zone matters only to exist.
    assert activity(zone, {:challenge, guid, :unlock, @hear_ye, 1}) == :ok
    guid
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@hear_ye] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp shortcut(data) do
    {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    %{spell: spell, reason: reason, source: source, add: add == 1}
  end

  # A reason-0 shortcut whose source is not a path mission makes the client fire
  # PlayerPathMissionUpdate with nil.
  defp refute_reason_0_shortcut(packets) do
    sent =
      for {:server_quest_spell_shortcut, data} <- packets,
          %{reason: 0} = s <- [shortcut(data)],
          do: s

    assert sent == [], "a challenge sent a reason-0 shortcut: #{inspect(sent)}"
  end

  setup do
    {:ok, zone: start_zone()}
  end

  test "the client tables make 457 the Ability challenge of the Vigilant Bell" do
    info = Challenge.info(@hear_ye)
    assert info.type == 1
    assert info.target == @vigilant_bell
    assert info.zone_id == 37
    assert info.restriction_zone == @lightreach
    assert info.tiers == [12]
  end

  test "starting and ending the challenge send no path-mission shortcut", %{zone: zone} do
    guid = join(zone)
    _ = Instance.info(zone)
    collect_packets(300)

    assert activity(zone, {:challenge, guid, :activate, @hear_ye, 1}) == :ok
    refute_reason_0_shortcut(collect_packets_for(1_000))

    assert activity(zone, {:challenge, guid, :abandon, @hear_ye, 1}) == :ok
    refute_reason_0_shortcut(collect_packets_for(1_000))
  end

  test "casting the Vigilant Bell as a challenge ability counts, and ends with the challenge",
       %{zone: zone} do
    guid = join(zone)
    _ = Instance.info(zone)
    assert activity(zone, {:challenge, guid, :activate, @hear_ye, 1}) == :ok
    collect_packets(300)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @vigilant_bell,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(fn -> count(zone, guid) == 1 end, 3_000),
           "casting the Vigilant Bell did not count"

    assert activity(zone, {:challenge, guid, :abandon, @hear_ye, 1}) == :ok
  end

  test "the bell is not cast for a challenge that is not running", %{zone: zone} do
    guid = join(zone)
    _ = Instance.info(zone)
    collect_packets(300)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @vigilant_bell,
      target_id: 0,
      client_cast_id: 7
    })

    assert collect_packets_for(1_000) == [], "the bell was cast with no challenge running"
    assert count(zone, guid) == nil
  end
end
