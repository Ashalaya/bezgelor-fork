defmodule BezgelorWorld.Zone.CreatureRestTest do
  @moduledoc """
  Resting creatures (`Zone.CreatureRest`, `creature_rest_cycles.json`): a Shoveljaw Crusher or Boulderback is created
  dug in (StandState 2, the `/sleep` pose), gets up, walks a few metres from its spawn and digs in
  again; a fight brings it up and it lies down after it. A Whimthorn stays hidden.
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
    candidates = for state <- [0, 2, 3], emote <- [0, 32], into: %{}, do: {encode(guid, state, emote), {state, emote}}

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
    assert %{emote_id: 32, stand_state: 2, walk_m: {3, 8}} = RestCycles.get(@crusher)
    assert %{walk_m: {0, 0}} = RestCycles.get(@whimthorn)
    assert RestCycles.get(2409) == RestCycles.get(@crusher)
    assert RestCycles.get(13_389) == nil
  end

  test "a Crusher is created dug in: StandState 2 in its create" do
    {guid, cs} = spawn_creature(@crusher)
    c = creature(cs, guid)
    assert c.stand_state == 2
    assert %{phase: :asleep} = c.rest

    create = ServerEntityCreate.from_creature(c)
    assert Enum.any?(create.stats, &match?({12, _, 2}, &1))
  end

  test "it gets up, walks 3-8 m from its spawn, and digs in again" do
    {guid, cs} = spawn_creature(@crusher)
    cs = set_rest(cs, guid, %{phase: :asleep, at: 1_000})

    # Up: StandState Stand (the client plays SleeptoStand), no longer lying for new viewers.
    cs = tick(cs, 1_000)
    assert [{0, 0}] = stand_states(guid)
    c = creature(cs, guid)
    assert %{phase: :rising, at: 6_000} = c.rest
    refute Map.has_key?(c, :stand_state)
    refute Enum.any?(ServerEntityCreate.from_creature(c).stats, &match?({12, _, 2}, &1))

    # After the get-up clip it walks: the entity is where the walk ends, 3-8 m from its spawn.
    cs = tick(cs, 6_000)
    c = creature(cs, guid)
    assert c.ai.state == :wandering
    assert %{phase: :walking} = c.rest
    walked = distance(c.entity.position, @spawn)
    assert walked >= 2.99 and walked <= 8.01, "walked #{walked} m"
    arrive = 6_000 + c.ai.movement_duration

    # Arrived: stands settle_ms (2 s), then digs in with the /sleep emote (StandState 2, emote 32).
    cs = tick(cs, arrive + 10)
    assert creature(cs, guid).ai.state == :idle
    cs = tick(cs, arrive + 20)
    assert %{phase: :awake} = creature(cs, guid).rest
    _ = stand_states(guid)

    cs = tick(cs, arrive + 2_100)
    assert [{0, 0}, {2, 32}] = stand_states(guid)
    c = creature(cs, guid)
    assert c.stand_state == 2
    assert %{phase: :asleep, at: at} = c.rest
    assert (at - (arrive + 2_100)) in 30_000..90_000
    # It lies where it stopped.
    assert distance(c.entity.position, @spawn) == walked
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
    refute Map.has_key?(c, :stand_state)
  end

  test "a Whimthorn stays hidden however long a player stands near" do
    {guid, cs} = spawn_creature(@whimthorn)
    cs = Enum.reduce(1..5, cs, fn i, cs -> tick(cs, i * 600_000) end)
    assert stand_states(guid) == []
    c = creature(cs, guid)
    assert c.stand_state == 2
    assert c.ai.state == :idle
    assert c.entity.position == @spawn
  end
end
