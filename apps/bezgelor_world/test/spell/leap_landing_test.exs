defmodule BezgelorWorld.Spell.LeapLandingTest do
  @moduledoc """
  The Warrior's Leap in a zone, packet by packet. Leap (Spell4 32128) proxies its
  ForcedMove (43051: kind 3, 20 m forward over 500 ms, a 4 m arc), and 43051 proxies
  the landing hit (43046: a 6 m circle of damage) with a delayTime of 700 ms. The
  caster's client makes the jump itself from the ForcedMove effect in ServerSpellGo
  (client 0x1405d6c10), so the landing hit has to come when and where the jump ends:
  ServerSpellStart and ServerSpellGo of 43046 about 700 ms after the jump's, centred
  on the landing point. They used to come at take-off, hitting what stood there.
  See docs/research/2026-10-13-leap-landing.md.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @pos {500.0, 10.0, 500.0}
  @yaw 0.75
  @leap 18_359
  @jump 43_051
  @landing_hit 43_046

  setup do
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # Forwards every packet the zone sends this "connection", with the time it was sent.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, System.monotonic_time(:millisecond), opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn) do
    player = %Entity{
      guid: EntityId.player(77),
      type: :player,
      name: "Leaper",
      level: 6,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(zone, player, %{id: 77, class: 1, level: 6, faction_id: 166}, conn)
  end

  # `distance` along the player's facing (negative: behind), as ForcedMove and telegraphs place it.
  defp ahead(distance) do
    {x, y, z} = @pos
    {x - :math.sin(@yaw) * distance, y, z - :math.cos(@yaw) * distance}
  end

  # A hostile creature standing still at `position`, with no deflect or glance chance.
  defp hostile_creature(world_id, position) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity = %{c.entity | position: position, health: 100_000, max_health: 100_000}

        c
        |> Map.put(:entity, Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0}))
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
        |> Map.put(:ai, BezgelorCore.AI.new(position, wander_enabled: false))
      end)

    guid
  end

  defp collect(acc, timeout) do
    receive do
      {:sent, t, opcode, data} -> collect([{t, opcode, data} | acc], timeout)
    after
      timeout -> Enum.reverse(acc)
    end
  end

  defp leap(zone) do
    Instance.cast_spell(zone, EntityId.player(77), %{spell4_base_id: @leap, client_cast_id: 1})
    collect([], 1_500)
  end

  # ServerSpellStart / ServerSpellGo both begin with the cast id; Start then has the Spell4 (18 bits).
  defp cast_id(data), do: data |> PacketReader.new() |> PacketReader.read_uint32() |> elem(1)

  defp started_spell(data) do
    {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
    spell4
  end

  defp starts(packets),
    do: for({t, :server_spell_start, data} <- packets, do: {t, started_spell(data), cast_id(data)})

  defp go_time(packets, id),
    do: Enum.find_value(packets, fn {t, op, data} -> op == :server_spell_go and cast_id(data) == id and t end)

  defp health(guid), do: CreatureManager.get_creature(guid).entity.health

  test "the landing hit comes 700 ms after the jump, at the landing point", %{zone: zone, world_id: w} do
    conn = connection()
    landing = hostile_creature(w, ahead(20.0))
    take_off = hostile_creature(w, ahead(-3.0))
    enter(zone, conn)
    collect([], 300)

    packets = leap(zone)

    assert [{t_leap, 32_128, leap_id}, {t_jump, @jump, jump_id}, {t_land, @landing_hit, land_id} | _] =
             starts(packets)

    # Leap, then its ForcedMove at once (the client jumps on the ForcedMove's ServerSpellGo).
    assert go_time(packets, leap_id) - t_leap < 100
    assert go_time(packets, jump_id) - t_jump < 100

    # The jump's SetPosition for everyone else (the caster's own client ignores it,
    # 0x14057a830, as it moves itself).
    assert Enum.any?(packets, fn {t, op, _} -> op == :server_entity_command and t - t_jump < 100 end)

    # The landing hit: Spell4Effects 99534 delayTime 700 after the jump; its Start and Go together.
    assert t_land - t_jump >= 650
    assert t_land - t_jump < 1_100
    assert go_time(packets, land_id) - t_land < 100

    # Centred where the jump ended: the creature at the landing point is hit, the one
    # behind the take-off point is not.
    assert health(landing) < 100_000
    assert health(take_off) == 100_000
  end

  # The landing as the caster's client sees it. The client keys spell objects by the
  # cast id across all casters (0x140561c30) and keeps them until ServerSpellFinish; a
  # ServerSpellStart with an id it holds re-uses that object and replays the old
  # spell's start visuals on the old caster (0x140561780 -> 0x14053fbf0, 0x14053dd00).
  # The creature Leap lands on swings back about 200 ms after the landing; with
  # per-caster counters its first cast took id 1, Leap's own id, and the client played
  # Leap's start again (or another earlier ability of the player's) on the player,
  # cutting the landing. See docs/research/2026-10-14-leap-landing-cut.md.
  test "the landing plays out: every cast id is new, nothing ends Leap's casts early", %{zone: zone, world_id: w} do
    conn = connection()
    target = hostile_creature(w, ahead(20.0))
    enter(zone, conn)
    # A client has the creature once its creature view creates it (BezgelorProtocol.CreatureView), and the creature's
    # casts go to the connections that have it (Zone.PlayerViews).
    CreatureViewers.add(target, conn)
    collect([], 300)

    packets = leap(zone)
    started = starts(packets)
    [{t_leap, 32_128, _} | _] = started

    chain = for {_, spell4, id} <- started, spell4 in [32_128, @jump, @landing_hit], do: id
    # Leap's own follow-ups (54606 Add Cell) aside, what else started is the creature's swing.
    swings = for {t, spell4, _id} <- started, spell4 not in [32_128, @jump, @landing_hit, 54_606], do: t - t_leap
    ids = Enum.map(started, &elem(&1, 2))

    assert length(chain) == 3
    assert CreatureManager.get_creature(target).entity.health < 100_000
    assert [_ | _] = swings, "the creature didn't swing back within the window: #{inspect(started)}"
    assert ids == Enum.uniq(ids), "a cast id repeats: #{inspect(started)}"

    # Nothing interrupts or removes the Leap chain's casts on the client, and none is
    # finished (#392) before the landing hit has gone off: the press and the jump wait for
    # the casts they proxied, the landing for its own follow-up.
    enders = [:server_spell_interrupted1, :server_spell_interrupted2, :server_spell_remove, :server_spell_buff_remove]

    for {t, op, data} <- packets, op in enders, t - t_leap < 1_500 do
      refute cast_id(data) in chain, "#{op} for a Leap cast at #{t - t_leap} ms"
    end

    [_, _, landing_id] = chain
    t_landing_go = go_time(packets, landing_id)
    finishes = for {t, :server_spell_finish, data} <- packets, cast_id(data) in chain, do: {cast_id(data), t}

    assert Enum.sort(Enum.map(finishes, &elem(&1, 0))) == Enum.sort(chain),
           "every Leap cast gets its ServerSpellFinish once the chain is done: #{inspect(finishes)}"

    for {id, t} <- finishes do
      assert t >= t_landing_go, "ServerSpellFinish for #{id} at #{t - t_leap} ms, before the landing hit"
      assert t >= go_time(packets, id)
    end
  end

  @tag :client_oracle
  test "the client accepts every packet of a Leap", %{zone: zone, world_id: w} do
    conn = connection()
    hostile_creature(w, ahead(20.0))
    enter(zone, conn)
    collect([], 300)

    packets = leap(zone)
    assert length(starts(packets)) >= 3

    for {_t, opcode, data} <- packets,
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, data)})
  end
end
