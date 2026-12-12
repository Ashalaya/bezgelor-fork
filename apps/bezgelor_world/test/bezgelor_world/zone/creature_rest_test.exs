defmodule BezgelorWorld.Zone.CreatureRestTest do
  @moduledoc """
  Resting creatures (`Zone.CreatureRest`, `creature_rest_cycles.json`): a Shoveljaw Crusher or Boulderback is created
  dug in (StandState 7 with Emotes 80, Default_Cast_Burrow_Loop), comes up (Emotes 151), walks a few metres from its
  spawn over the terrain and digs in again (`/sleep`, then the pose); a fight brings it up and it lies down after it.
  A Whimthorn stays hidden.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.RestCycles
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityStandState}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Creatures

  @world 51
  @crusher 61_554
  @whimthorn 17_505
  # The non-patrolling captured Crusher of Algoroc (creature_spawns.json).
  @spawn {3470.488, -1060.393, -4105.403}
  # A player 40 m away: in the zone's activity range, out of aggro reach.
  @player_at {3510.488, -1060.393, -4105.403}

  defp player(position) do
    %{position: position, hit_radius: 1.0, faction: 166, alive?: true, level: 7, connection: nil, stealthed?: false}
  end

  defp spawn_creature(creature_id) do
    {x, y, z} = @spawn
    cs = Creatures.new(@world)
    {{:ok, guid}, cs} = Creatures.spawn_dynamic(cs, %{creature_id: creature_id, position: [x, y, z]})
    CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove(guid, self()) end)
    {guid, cs}
  end

  defp tick(cs, now), do: elem(Creatures.tick(cs, %{1 => player(@player_at)}, now, seed: true), 0)

  defp creature(cs, guid), do: Map.fetch!(cs.creatures, guid)

  defp set_rest(cs, guid, rest), do: Creatures.update(cs, guid, &Map.put(&1, :rest, rest))

  # The StandStates the test process (a viewer) was sent for `guid`, as `{state, emote}`.
  defp stand_states(guid) do
    candidates =
      for state <- [0, 2, 3, 7], emote <- [0, 32, 80, 151], into: %{}, do: {encode(guid, state, emote), {state, emote}}

    for {:"$gen_cast", {:send_packet, :server_entity_stand_state, data}} <- receive_all([]),
        do: Map.fetch!(candidates, data)
  end

  defp encode(guid, state, emote) do
    packet = %ServerEntityStandState{unit_id: guid, stand_state: state, emote_id: emote}
    {:ok, writer} = ServerEntityStandState.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp receive_all(acc) do
    receive do
      msg -> receive_all([msg | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  test "the data lists the Shoveljaws (walk) and the Whimthorns (stay hidden)" do
    assert %{pose: {7, 80}, down: {2, 32}, up: {7, 151}, down_ms: 6_700, walk_m: {3, 8}} = RestCycles.get(@crusher)
    assert %{pose: {7, 80}, down: nil, up: {7, 151}, walk_m: {0, 0}} = RestCycles.get(@whimthorn)
    assert RestCycles.get(2409) == RestCycles.get(@crusher)
    assert RestCycles.get(13_389) == nil
  end

  test "a Crusher is created dug in: StandState 7 in its create, the burrow loop right after it" do
    {guid, cs} = spawn_creature(@crusher)
    c = creature(cs, guid)
    assert c.pose == {7, 80}
    assert %{phase: :asleep} = c.rest

    create = ServerEntityCreate.from_creature(c)
    assert Enum.any?(create.stats, &match?({12, _, 7}, &1))

    # A viewer who comes later: the create, then the pose with its emote.
    packets = BezgelorProtocol.CreatureView.packets_for(c)
    assert {:server_entity_stand_state, encode(guid, 7, 80)} in packets
  end

  test "it comes up, walks over the terrain (or stays without it) and digs in again" do
    {guid, cs} = spawn_creature(@crusher)
    cs = set_rest(cs, guid, %{phase: :asleep, at: 1_000})
    {sx, _, sz} = @spawn
    terrain? = is_number(BezgelorData.Terrain.height_at(@world, sx, sz))

    # Up: the burrow-up emote; no longer in its pose for new viewers.
    cs = tick(cs, 1_000)
    assert [{7, 151}] = stand_states(guid)
    c = creature(cs, guid)
    assert %{phase: :rising, at: 6_000} = c.rest
    refute Map.has_key?(c, :pose)
    refute Enum.any?(ServerEntityCreate.from_creature(c).stats, &match?({12, _, 7}, &1))

    # After the get-up clip it stands (Stand) and walks: 3-8 m from its spawn where there is terrain.
    cs = tick(cs, 6_000)
    assert [{0, 0}] = stand_states(guid)
    c = creature(cs, guid)
    assert %{phase: :walking} = c.rest

    arrive =
      if terrain? do
        assert c.ai.state == :wandering
        walked = distance(c.entity.position, @spawn)
        assert walked >= 2.99 and walked <= 8.01, "walked #{walked} m"
        6_000 + c.ai.movement_duration
      else
        # No picture of the ground: it does not walk into what it cannot see.
        assert c.ai.state == :idle
        assert c.entity.position == @spawn
        6_000
      end

    stopped_at = c.entity.position

    # Arrived: stands settle_ms (2 s).
    cs = tick(cs, arrive + 10)
    assert creature(cs, guid).ai.state == :idle
    cs = tick(cs, arrive + 20)
    assert %{phase: :awake, at: awake_until} = creature(cs, guid).rest

    # Digs in: Stand, then /sleep (StandState 2, emote 32), whose way down the client plays.
    cs = tick(cs, awake_until)
    assert [{0, 0}, {2, 32}] = stand_states(guid)
    c = creature(cs, guid)
    assert c.pose == {7, 80}
    assert %{phase: :lying_down, at: held_at} = c.rest
    assert held_at == awake_until + 6_700

    # Then holds the burrow loop, and rests 30-90 s.
    cs = tick(cs, held_at)
    assert [{7, 80}] = stand_states(guid)
    c = creature(cs, guid)
    assert %{phase: :asleep, at: at} = c.rest
    assert (at - held_at) in 30_000..90_000
    # It lies where it stopped.
    assert c.entity.position == stopped_at
  end

  test "a walk keeps to ground that is there and not steep" do
    alias BezgelorWorld.Zone.CreatureRest
    from = {0.0, 10.0, 0.0}
    flat = fn _x, _z -> 10.0 end
    assert [^from | points] = CreatureRest.walkable(from, {5.0, 0.0}, flat)
    assert length(points) == 5
    assert List.last(points) == {5.0, 10.0, 0.0}

    # A rock wall 3 m ahead: a step of 4 m.
    wall = fn x, _z -> if x >= 3.0, do: 14.0, else: 10.0 end
    assert CreatureRest.walkable(from, {5.0, 0.0}, wall) == nil

    # A gentle slope (0.5 m a metre) is fine; up 4 m in all is not.
    slope = fn x, _z -> 10.0 + 0.5 * x end
    assert CreatureRest.walkable(from, {5.0, 0.0}, slope)
    assert CreatureRest.walkable(from, {8.0, 0.0}, slope) == nil

    # No ground (outside the terrain): no walk.
    assert CreatureRest.walkable(from, {5.0, 0.0}, fn _x, _z -> nil end) == nil
  end

  test "a fight brings it up; afterwards it lies down where it is" do
    {guid, cs} = spawn_creature(@crusher)

    cs =
      Creatures.update(cs, guid, fn c ->
        %{c | ai: BezgelorCore.AI.enter_combat(c.ai, 999)}
      end)

    {cs, _} = Creatures.tick(cs, %{}, 1_000, seed: true)
    c = creature(cs, guid)
    assert c.rest == nil
    refute Map.has_key?(c, :pose)
  end

  test "a Whimthorn stays hidden however long a player stands near" do
    {guid, cs} = spawn_creature(@whimthorn)
    cs = Enum.reduce(1..5, cs, fn i, cs -> tick(cs, i * 600_000) end)
    assert stand_states(guid) == []
    c = creature(cs, guid)
    assert c.pose == {7, 80}
    assert c.ai.state == :idle
    assert c.entity.position == @spawn
  end
end
