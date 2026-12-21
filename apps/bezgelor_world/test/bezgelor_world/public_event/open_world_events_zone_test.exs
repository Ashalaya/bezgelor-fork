defmodule BezgelorWorld.OpenWorldEventsZoneTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.OpenWorldEventsZoneTest do
  @moduledoc """
  The generated open-world events (`public_event_open_world.json`) in a real zone instance, one for each rule they
  rest on, with the client oracle checking every packet when it is available:

    * static units tagged near the anchor (Elder Stalagmight 255),
    * units the event spawns for an objective, named by the objective's text (Organic Dismemberment 520),
    * a Script objective credited by activations of a unit the event spawns (Battle For Sterling Lake 201),
    * activating a unit by the plain key (a unit with no activate spell) counts for an event,
    * an event named after a zone: it starts when a player enters the zone and takes the zone's players (Beast Den 539),
    * a quest that waits for the event starts it again while it rests (Moodie Altar 548).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore

  defp zone(events),
    do: start_zone(public_events: events, scripts: [{:map, :all, BezgelorWorld.OpenWorldEventsZoneTest.Spawner, nil}])

  defp spawn_units(zone, creature_id, position, count \\ 1) do
    before = creatures_of(zone, creature_id, position, 120.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, count}])
    (creatures_of(zone, creature_id, position, 120.0) |> Enum.map(& &1.entity.guid)) -- before
  end

  defp near({x, y, z}, dx \\ 3.0, dz \\ 3.0), do: {x + dx, y, z + dz}

  test "Elder Stalagmight (255): a static unit near the anchor starts the event and is its unit; its death ends it" do
    d = Definitions.get(255)
    zone = zone([d])
    [unit] = spawn_units(zone, 36_893, near(d.anchor, 5.0, 5.0))
    player = enter(zone, connection(), position: near(d.anchor))

    await_packet(:server_public_event_start, 4_000)
    assert %{255 => %{status: :active, units: 1}} = public_events(zone)

    damage(zone, unit, player, 100_000_000)
    await_packet(:server_public_event_end, 4_000)
    assert %{255 => %{status: :success}} = public_events(zone)
  end

  test "Organic Dismemberment (520): the event spawns the creature its objective text names; killing it ends the event" do
    d = Definitions.get(520)
    zone = zone([d])
    player = enter(zone, connection(), position: near(d.anchor), health: 100_000_000)

    await_packet(:server_public_event_start, 4_000)
    [unit] = eventually(fn -> match?([_], creatures_of(zone, 26_325, d.anchor, 120.0)) and creatures_of(zone, 26_325, d.anchor, 120.0) end, 4_000)

    damage(zone, unit.entity.guid, player, 100_000_000)
    await_packet(:server_public_event_end, 4_000)
    assert %{520 => %{status: :success}} = public_events(zone)
  end

  test "Battle For Sterling Lake (201): ten Primal Water Cores are spawned, ten activations complete the Script objective" do
    d = Definitions.get(201)
    zone = zone([d])
    player = enter(zone, connection(), position: near(d.anchor), health: 100_000_000)

    await_packet(:server_public_event_start, 4_000)
    cores = eventually(fn -> match?([_, _, _, _, _, _, _, _, _, _], creatures_of(zone, 31_859, d.anchor, 120.0)) and creatures_of(zone, 31_859, d.anchor, 120.0) end, 4_000)
    assert length(cores) == 10

    # One at a time: a core takes its Creature2 activateSpellCastTime (2 s), and a new
    # activation replaces the one in flight. So each waits for the one before to count, however
    # long the zone takes over it (GitHub #937).
    for {c, n} <- Enum.with_index(cores, 1) do
      Instance.activate_unit(zone, player, c.entity.guid, :cast)

      assert eventually(fn -> match?(%{201 => %{objectives: %{681 => ^n}}}, public_events(zone)) end, 10_000),
             "activation #{n} did not count: #{inspect(public_events(zone)[201][:objectives])}"
    end

    await_packet(:server_public_event_end, 4_000)
    assert %{201 => %{status: :success}} = public_events(zone)
  end

  test "activating a unit that has no activate spell (the key) counts for an event's credit rule" do
    # Event 154 (the Dominion Ultrabot) with objective 371 credited by activating a Hycrest Citizen (7613).
    citizen = 7_613
    defs = Definitions.parse(%{"events" => [%{"id" => 154, "start" => %{"kind" => "script"}, "anchor" => [0.0, 0.0, 0.0], "radius" => 60, "credit" => %{"371" => %{"activate" => [citizen]}}}]}) |> Map.values()
    zone = zone(defs)
    player = enter(zone, connection(), position: {1.0, 0.0, 1.0})
    [npc] = spawn_units(zone, citizen, {2.0, 0.0, 2.0})
    assert :ok = activity(zone, {:start, 154, :gm})
    await_packet(:server_public_event_start, 3_000)

    Instance.activate_unit(zone, player, npc, :plain)
    await_packet(:server_public_event_end, 3_000)
    assert %{154 => %{status: :success}} = public_events(zone)
  end

  test "Beast Den (539): entering its zone starts it, the player is a member from far away, six Girrok die" do
    d = Definitions.get(539)
    assert d.start.kind == :zone and d.start.zone_id == 4111 and d.scope == :zone
    zone = zone([d])
    far = {elem(d.anchor, 0) + 900.0, elem(d.anchor, 1), elem(d.anchor, 2)}
    player = enter(zone, connection(), position: far, health: 100_000_000)

    # Outside the zone nothing starts; entering it (ClientZoneChange) does.
    Process.sleep(1_300)
    assert public_events(zone) == %{}
    Instance.zone_entered(zone, player, 4111)
    await_packet(:server_public_event_start, 4_000)
    assert %{539 => %{status: :active, members: 1}} = public_events(zone)

    girrok = eventually(fn -> match?([_, _, _, _, _, _], creatures_of(zone, 19_562, d.anchor, 120.0)) and creatures_of(zone, 19_562, d.anchor, 120.0) end, 4_000)
    for c <- girrok, do: damage(zone, c.entity.guid, player, 100_000_000)
    await_packet(:server_public_event_end, 4_000)
    assert %{539 => %{status: :success}} = public_events(zone)
  end

  describe "a quest that waits for the event (548, Bubble Blockade 8889)" do
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)
      :ok
    end

    defp restarts?(d, quest?) do
      if quest? do
        {:ok, info} = BezgelorWorld.Quest.Info.get(8889)
        MemoryStore.save_quest(7701, %{id: 8889, state: 1, flags: 0, objectives: List.duplicate(0, length(info.objectives)), reset: nil})
      end

      zone = zone([d])
      _player = enter(zone, connection(), position: near(d.anchor), health: 100_000_000)
      await_packet(:server_public_event_start, 4_000)
      assert :ok = activity(zone, {:stop, 548, :failure})
      assert %{548 => %{status: :failure}} = public_events(zone)
      Process.sleep(2_500)
      match?(%{548 => %{status: :active}}, public_events(zone))
    end

    test "it starts again at once for the player who holds the quest" do
      assert restarts?(Definitions.get(548), true)
    end

    test "without the quest the event rests for its cooldown" do
      refute restarts?(Definitions.get(548), false)
    end
  end
end
