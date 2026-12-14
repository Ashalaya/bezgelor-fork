defmodule BezgelorWorld.Combat.MomentOfOpportunityTest do
  @moduledoc """
  A creature's cast interrupted by crowd control (no interrupt armor left):
  its viewers see the cast bar stop (ServerSpellFinish), it gets a Moment of
  Opportunity (Vulnerability, CCState 9, 4 s: it stops acting) and takes 50%
  more damage (DamageCalculator).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode

  @kick 38017
  # [Brawler] Yeti - Melee Charged Attack: a 3 s cast.
  @charged_attack 3943
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp spell_start(payload) do
    r = PacketReader.new(payload)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    {cast_id, spell4}
  end

  test "interrupting a creature's cast: the cast bar stops, Moment of Opportunity, +50% damage", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 1, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 3.0), health: 100_000)
    conn = zone_state(ctx.zone).player_info[player].connection
    view(creature, conn)

    :ok = BezgelorWorld.Zone.Instance.update_creature(ctx.zone, creature, &Map.put(&1, :attack_override, @charged_attack))
    BezgelorWorld.Zone.Instance.creature_enter_combat(ctx.zone, creature, player)

    # It starts the 3 s charged attack.
    {cast_id, _} =
      eventually(
        fn ->
          Enum.find_value(collect(200, 1), fn
            {:server_spell_start, data} -> (s = spell_start(data)) && elem(s, 1) == @charged_attack && s
            _ -> nil
          end)
        end,
        8_000,
        "the creature never started its cast"
      )

    # Kick (knockdown) lands on it mid-cast: no armor, so it interrupts.
    cast(ctx.zone, player, @kick, creature)
    packets = collect(1_000, 1)

    finished =
      for {:server_spell_finish, data} <- packets,
          {:ok, id, _} = data |> PacketReader.new() |> PacketReader.read_uint32(),
          do: id

    assert cast_id in finished, "no ServerSpellFinish for the interrupted cast #{cast_id}"

    c = creature(ctx.zone, creature)
    assert 9 in BezgelorWorld.Spell.Auras.cc_states(c.auras), "no Vulnerability on the creature"

    # Its health bar is purple and hits on it land. A direct hit's result rides in its ServerSpellGo
    # (the client logs it from there; the result has no vulnerable bit). The +50% is
    # DamageCalculatorTest's.
    flush_sent()
    BezgelorWorld.Zone.Instance.set_target(ctx.zone, player, creature)
    Process.sleep(1_100)
    BezgelorWorld.Zone.Instance.default_attack(ctx.zone, player)

    hits = for {^player, ^creature, _spell, amount} <- SpellPacketDecode.go_hits(collect(1_000, 1)), do: amount
    assert Enum.any?(hits, &(&1 > 0)), "no hit on the vulnerable creature in #{inspect(hits)}"

    # No swings while it lasts; 4 s later it's gone and the creature fights on.
    eventually(fn -> 9 not in BezgelorWorld.Spell.Auras.cc_states(creature(ctx.zone, creature).auras) end, 6_000)
    assert_consistent(ctx.zone)
  end

  # Interrupt `attack` (a creature cast) with `interrupt` (a Spell4Base) cast by a player of `class`
  # standing `distance` m from the creature; returns the zone's view of the creature afterwards and
  # the ServerSpellFinish cast ids its viewers got.
  defp interrupt_cast(ctx, attack, interrupt, class, distance) do
    yaw = 0.0
    player = enter_player(ctx.zone, 1, position: @pos, yaw: yaw, health: 1_000_000, class: class, level: 16)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, distance), health: 100_000, level: 16)
    conn = zone_state(ctx.zone).player_info[player].connection
    view(creature, conn)

    :ok = BezgelorWorld.Zone.Instance.update_creature(ctx.zone, creature, &Map.put(&1, :attack_override, attack))
    BezgelorWorld.Zone.Instance.creature_enter_combat(ctx.zone, creature, player)

    {cast_id, _} =
      eventually(
        fn ->
          Enum.find_value(collect(200, 1), fn
            {:server_spell_start, data} -> (s = spell_start(data)) && elem(s, 1) == attack && s
            _ -> nil
          end)
        end,
        8_000,
        "the creature never started its cast"
      )

    cast(ctx.zone, player, interrupt, creature)
    packets = collect(1_000, 1)

    finished =
      for {:server_spell_finish, data} <- packets,
          {:ok, id, _} = data |> PacketReader.new() |> PacketReader.read_uint32(),
          do: id

    {cast_id, finished, creature(ctx.zone, creature)}
  end

  # Flurry of the Buzzbing (35963), a Protostar Honeyworks Buzzbing's ability: Multiphase, no
  # castTime, its bar the sum of its five SpellPhase delays (2466 ms, `CastMethod.duration/1`).
  # The interrupt stops it (`Caster.interrupt_under_way/2` reads that duration), so it earns the
  # Moment of Opportunity a cast with a castTime earns.
  @flurry 35963
  test "interrupting a multiphase cast without a castTime: Moment of Opportunity", ctx do
    {cast_id, finished, c} = interrupt_cast(ctx, @flurry, @kick, 1, 1.5)

    assert cast_id in finished, "no ServerSpellFinish for the interrupted cast #{cast_id}"
    assert 9 in BezgelorWorld.Spell.Auras.cc_states(c.auras), "no Vulnerability on the creature"
  end

  # The report's case: a Stalker's Stagger (Spell4Base 23173, a 2.5 s stun through 38780) on a
  # Buzzbing's Ground Slam (44638, a 2.2 s cast).
  @stagger 23173
  @ground_slam 44638
  test "a Stalker's Stagger interrupting a creature's cast: Moment of Opportunity", ctx do
    {cast_id, finished, c} = interrupt_cast(ctx, @ground_slam, @stagger, 5, 3.0)

    assert cast_id in finished, "no ServerSpellFinish for the interrupted cast #{cast_id}"
    assert 9 in BezgelorWorld.Spell.Auras.cc_states(c.auras), "no Vulnerability on the creature"
  end
end
