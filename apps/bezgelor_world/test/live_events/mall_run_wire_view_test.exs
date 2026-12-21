defmodule BezgelorWorld.LiveEvents.MallRunWireViewTest do
  @moduledoc """
  What the player's session is sent when the SuperMall's Main Event moves from stage to stage.

  The run is played in the real order (the greeting, the drawn stations, the showroom's gather, the four
  Proto-Turrets, then the two Hyper-Bots, then the Proto-Probe). The player's connection is the test's
  recording connection (`connection/0`): every packet the zone sends it arrives as `{:sent, opcode, data, _}`
  and every `Connection.send_packet` of a creature create is a `:server_entity_create` whose first 32 bits
  are the creature's guid. After each stage's kill the test asserts that the next stage's units exist in the
  zone AND that their creates reached this session, from the position the player stands at (the showroom's
  marker, the Ferris Wheel's marker, and the spot the bot program stood on after the fourth turret).

  A fourth case stands the player beyond the 200 m view range of the units and asserts what the zone does
  then: it sends them nothing (the connection's own view sync sends the create when the player comes back).
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 600_000

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @showroom_gather 4578
  @main 4577
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468

  # Where the bot program stood after the fourth turret (its log: "showroom gather: at [321.7, -864.5, 273.6]").
  @bot_spot {321.7, -864.5, 273.6}
  # 2.5 m from the Ferris Wheel marker (172.5, -863.6, 257.8).
  @ferris_spot {175.0, -863.6, 257.8}

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_302,
      scripts: Stations.zone_scripts(),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone),
    do: zone |> activity(:public_events) |> Map.get(:running) |> Enum.find(&(&1.id == @event))

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp kill(zone, player, unit), do: damage(zone, unit.entity.guid, player, 100_000_000)

  # A recording connection that stamps each create the moment the zone sends it (the test process reads
  # its mailbox later, which would hide when a create really went out).
  defp stamped_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, :server_entity_create, <<guid::little-32, _::bitstring>>}} ->
            send(test, {:created, guid, System.monotonic_time(:millisecond)})

          _other ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # Wait for a stage's units to stand, then up to 12 s for their creates to be sent to the session. Returns the
  # units, their guids and the creates seen ({guid => ms after the units were found}).
  defp units_reach_session(zone, creatures, count, acc, stage, wait? \\ true) do
    units =
      eventually(
        fn ->
          found = Enum.flat_map(creatures, &alive(zone, &1))
          length(found) >= count and found
        end,
        8_000
      ) || flunk("stage #{stage}: #{count} of #{inspect(creatures)} never stood in the zone")

    t_found = System.monotonic_time(:millisecond)
    guids = for u <- units, do: u.entity.guid

    seen =
      if wait?,
        do: collect_creates(guids, t_found, System.monotonic_time(:millisecond) + 12_000, acc),
        else: acc

    {units, guids, seen}
  end

  # Creates come as {:created, guid, at}; `acc` maps guid => ms since `t_found` (negative: sent before the units were found).
  defp collect_creates(guids, t_found, deadline, acc) do
    acc =
      receive do
        {:created, guid, at} -> collect_creates_note(acc, guid, at - t_found)
      after
        100 -> acc
      end

    cond do
      Enum.all?(guids, &Map.has_key?(acc, &1)) -> acc
      System.monotonic_time(:millisecond) > deadline -> acc
      true -> collect_creates(guids, t_found, deadline, acc)
    end
  end

  defp collect_creates_note(acc, guid, ms), do: Map.put_new(acc, guid, ms)

  defp play_to_main_event(zone, player) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)
    Stations.play_drawn(zone, player, [])
    await_status(zone, @showroom_gather, :active)
    move(zone, player, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)
  end

  setup do
    Stations.check!()
    id = 975_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {name, spot} <- [marker: nil, bot_spot: @bot_spot, ferris_spot: @ferris_spot] do
    @spot spot
    @name name
    test "the Main Event's bots and probe are created for the session (player at #{name})", %{
      id: id
    } do
      zone = zone()
      conn = stamped_connection()
      player = enter(zone, conn, id: id, position: wl(@entry), character: [level: 20])
      play_to_main_event(zone, player)
      if @spot, do: move(zone, player, @spot)

      # the four turrets
      {turrets, tg, _} = units_reach_session(zone, [@turret], 4, %{}, 5060, false)
      assert length(turrets) == 4
      # (The turrets stand from the zone's start: a real session gets them from its own view sync
      # (`BezgelorProtocol.CreatureView`), which this recording connection does not run. Only a unit
      # that appears while the player is in the zone is sent to the connection by the zone itself.)
      _ = tg
      for t <- turrets, do: kill(zone, player, t)
      await_status(zone, 5060, :succeeded)

      # the two Hyper-Bots
      {bots, bg, acc} = units_reach_session(zone, @bots, 2, %{}, 5061)
      assert Enum.sort(for b <- bots, do: b.entity.creature_id) == Enum.sort(@bots)

      assert Enum.all?(bg, &Map.has_key?(acc, &1)),
             "the bots #{inspect(bg)} stand in the zone but their creates were not sent to the session within 12 s (seen: #{inspect(acc)})"

      for b <- bots, do: kill(zone, player, b)
      await_status(zone, 5061, :succeeded)

      # the probe
      {[probe], pg, acc} = units_reach_session(zone, [@probe], 1, %{}, 5062)
      assert probe.entity.creature_id == @probe

      assert Enum.all?(pg, &Map.has_key?(acc, &1)),
             "the probe #{inspect(pg)} stands in the zone but its create was not sent within 12 s"
    end
  end

  test "a player beyond the 200 m view range is sent no create when the stage opens (control)", %{
    id: id
  } do
    zone = zone()
    conn = stamped_connection()
    player = enter(zone, conn, id: id, position: wl(@entry), character: [level: 20])
    play_to_main_event(zone, player)
    move(zone, player, wl(@greeter_marker))

    for t <- alive(zone, @turret), do: kill(zone, player, t)
    await_status(zone, 5060, :succeeded)
    {_units, guids, seen} = units_reach_session(zone, @bots, 2, %{}, 5061)
    assert Enum.all?(guids, &(not Map.has_key?(seen, &1)))
  end
end
