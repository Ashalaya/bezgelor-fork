defmodule BezgelorWorld.E2E.EvilFromTheEtherGroupSessionTest do
  @moduledoc """
  Evil from the Ether (expedition, world 3404, finder map 107, type 8) with five headless clients
  (level 22: Warrior, Medic, Esper, Stalker, Spellslinger): they group up, queue as a party, pass the
  role check and the ready check, are taken into the group's instance and play public event 781 from
  Captain Weir's first talk to the last:

    * the group walks to the airlock, the power plant, the crew quarters, the teleport controls
      (ClientEntityCommand), is taken into the Medical Bay, to the upper deck and back by the phase scripts;
    * the rooms' creatures appear as their phase begins; the Katja Zarkhov fight is the creature's
      death by damage (she is killed, not fought), the drive schematics drop where she stood;
    * the clicks (the door control, the crates, the repaired control, the logs) are advanced through
      the GM interface, as in the zone test (`matching/expedition_zone_test.exs`);
    * the event ends in success with all three bonus objectives (gold): every client gets
      ServerPublicEventEnd, ServerExperienceGained and MatchFinished; five medals; no lockout.

  The level gate: a level 21 character queueing for map 107 gets the finder's Level result (the game
  type admits 22 and up). The run by command is the same walk (`!instance enter 3404`).
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [move: 2, until: 2]

  @moduletag timeout: 900_000

  @world 3404
  @map 107
  @event 781

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_efte_group_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_efte_group_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_efte_group_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: GroupRun.players("Ether", 22)}
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp status(zone, id, wanted),
    do:
      until(
        fn -> GroupRun.objective_status(zone, @event, id) == wanted end,
        "objective #{id} #{wanted}: #{inspect(GroupRun.objective_status(zone, @event, id))}"
      )

  defp advance(zone, id, n \\ 1),
    do: assert(:ok = Instance.activity(zone, {:advance, @event, id, n}))

  defp count(zone, id), do: length(GroupRun.alive(zone, id))

  # The real step: the creatures are killed by damage, as a player's hits would (the kill path, its credit).
  defp kill(zone, killer, id) do
    for c <- GroupRun.alive(zone, id), do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)
  end

  # The real step: a player uses the unit (a control, a console).
  defp use_unit(zone, player, id) do
    [c] = GroupRun.alive(zone, id)
    Instance.activate_unit(zone, player, c.entity.guid, :cast)
  end

  defp wait_count(zone, id, n),
    do: until(fn -> count(zone, id) == n end, "#{n} of creature #{id}, have #{count(zone, id)}")

  # Everyone to a place (a walk, over the wire).
  defp gather(clients, place), do: Enum.map(clients, &move(&1, wl(place)))

  # The ship's crew is hostile; the group stands through it (health raised), the ones that are not the
  # creature being waited for are put down so the walk is not interrupted.
  @hostile [71_025, 71_040, 71_042, 71_066, 71_068, 71_074, 71_466, 71_467, 71_468, 71_469]
  defp pacify(zone, killer) do
    for c <- GroupRun.alive(zone, @hostile),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)
  end

  defp play(zone, clients, killer) do
    pacify(zone, killer)

    for id <- [4944, 4947, 4942],
        do: assert(GroupRun.objective_status(zone, @event, id) == :active)

    # Captain Weir -> the airlock (phase 1); the group gathers there.
    advance(zone, 4895)
    status(zone, 4908, :active)
    wait_count(zone, 71_003, 1)
    clients = gather(clients, 50_278)
    status(zone, 4908, :succeeded)

    # Phase 2: the server takes the group from the airlock into the Shade's Medical Bay (issue 1575), through
    # ChangeWorld into the same instance, as for the upper deck.
    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the five in the event in the Medical Bay"
    )

    # The decontamination bay, the crates, the repaired control, the medbay.
    wait_count(zone, 71_283, 1)
    advance(zone, 4937)
    wait_count(zone, 71_322, 3)
    advance(zone, 4956, 3)
    status(zone, 4957, :active)
    wait_count(zone, 71_323, 1)
    advance(zone, 4957)
    wait_count(zone, 71_371, 1)
    advance(zone, 4938)
    wait_count(zone, 71_287, 1)
    advance(zone, 4939)

    # The corridor of lasers; the power plant.
    wait_count(zone, 71_311, 22)
    clients = gather(clients, 50_631)
    status(zone, 4940, :succeeded)
    wait_count(zone, 71_374, 1)
    advance(zone, 4941, 2)

    # The crew quarters, the organism, the waves, the teleport controls.
    status(zone, 4974, :active)
    clients = gather(clients, 50_622)
    status(zone, 4974, :succeeded)
    wait_count(zone, 71_621, 1)
    kill(zone, killer, 71_621)
    status(zone, 4975, :succeeded)
    # (retail's order, the tracker of two recordings: restore the teleporter, find it, the organisms that come out of it)
    wait_count(zone, 71_631, 1)
    use_unit(zone, killer, 71_631)
    status(zone, 4978, :succeeded)
    status(zone, 4976, :active)
    clients = gather(clients, 50_623)
    status(zone, 4976, :succeeded)
    wait_count(zone, 71_628, 2)
    kill(zone, killer, 71_628)
    status(zone, 4977, :succeeded)
    clients = gather(clients, 50_632)
    status(zone, 4979, :succeeded)

    # Phase 16: the server takes the group up to the upper deck: each client is sent through ChangeWorld
    # (into the same instance) and loads there again.
    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the five in the event on the upper deck"
    )

    pacify(zone, killer)
    clients = gather(clients, 50_348)
    status(zone, 4920, :succeeded)

    # The bridge access hall, the bridge, the drive, Katja.
    # The hall's portal: its three Tethered Organisms are tied to it; killing them destroys it (#2560).
    wait_count(zone, 71_132, 1)
    wait_count(zone, 71_133, 3)
    kill(zone, killer, 71_133)
    status(zone, 4921, :succeeded)
    assert count(zone, 71_132) == 0
    status(zone, 4922, :active)
    clients = gather(clients, 50_349)
    status(zone, 4922, :succeeded)
    # The bridge: three portals with four organisms each; the bar counts the portals destroyed.
    wait_count(zone, 71_221, 3)
    wait_count(zone, 71_133, 12)
    kill(zone, killer, 71_133)
    status(zone, 4923, :succeeded)
    assert count(zone, 71_221) == 0
    wait_count(zone, 71_228, 1)
    advance(zone, 4924)
    wait_count(zone, 71_037, 1)
    [katja] = GroupRun.alive(zone, 71_037)
    Instance.damage_creature(zone, katja.entity.guid, killer, 100_000_000)
    status(zone, 4925, :succeeded)
    wait_count(zone, 71_821, 1)
    advance(zone, 5013)

    # The escape: standing at the teleporter completes 4927; back to Weir's ship; all the crew logs; the last talk.
    status(zone, 4927, :active)
    clients = gather(clients, 50_343)
    status(zone, 4927, :succeeded)

    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    # (the five are members of the event again before the last objectives: a member still loading would miss the end)
    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the five in the event again"
    )

    status(zone, 4948, :active)
    advance(zone, 4947, 7)
    advance(zone, 4948)
    clients
  end

  defp run(ctx, enter) do
    {leader, members} = GroupRun.logged_in_group(ctx.port, ctx.players)
    clients = enter.([leader | members])
    zone = GroupRun.instance_zone(@world, ctx.players, @event)
    killer = BezgelorCore.EntityId.player(hd(ctx.players).character.id)
    {zone, play(zone, clients, killer)}
  end

  defp assert_gold(zone) do
    assert %{status: :success} = GroupRun.public_event(zone, @event)

    assert %{4944 => :succeeded, 4942 => :succeeded, 4947 => :succeeded} =
             GroupRun.public_event(zone, @event).bonus

    assert Enum.all?(Map.values(GroupRun.public_event(zone, @event).medals), &(&1 == 3)),
           "gold for all five"
  end

  test "a group of five of mixed classes queues for Evil from the Ether as a party, is matched into it and plays it to the end",
       ctx do
    {zone, clients} = run(ctx, &GroupRun.enter_by_finder(&1, ctx.players, 8, @map, @world))
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players, finder: true)
    assert_gold(zone)

    clients = GroupRun.leave_by_finder(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "five clients group up, enter Evil from the Ether by command and play it to the end",
       ctx do
    {zone, clients} = run(ctx, &GroupRun.enter_by_command(&1, @world))
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players)
    assert_gold(zone)

    clients = GroupRun.leave_by_command(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "a level 21 character is refused the finder's Evil from the Ether (the expedition is for 22 and up)",
       ctx do
    low = GroupRun.player("Lowefte", 9, 1, 21)
    client = GroupRun.enter(ctx.port, low)
    {client, result} = GroupRun.queue_result(client, 8, @map)
    assert result == BezgelorWorld.Matching.Result.code(:level)

    assert BezgelorWorld.Matching.Core.queued_types(
             BezgelorWorld.Matching.Manager.state(),
             low.character.id
           ) == []

    TestClient.close(client)
  end
end
