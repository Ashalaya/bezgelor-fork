defmodule BezgelorWorld.E2E.InfestationSessionTest do
  @moduledoc """
  Infestation (expedition, world 1232, entry level 19) over the wire with five headless clients of mixed classes at level 20:
  they log in, group up, queue as a party for the expedition through the group finder (map 74, a role check first), accept, are
  taken to world 1232 in one instance, told MatchEntered, and join public event 95.

  What is real: the login, the group, the finder (queue, role check, ready check, MatchJoined, ChangeWorld, MatchEntered), the
  level gate (a level 18 character is refused with the finder's Level result), the instance and its event, the packets, the
  creatures the phases spawn and the kills of the phase creatures (22669, 53820 and the Cyclopean Parasite 26833, taken down with
  the creature damage call, so the objective credit, the event's end, the experience reward and the finder's MatchFinished are
  the zone's own).

  What is simulated: the steps that are a player's action in the client (closing a vent, the hull breaches, the contaminated
  shiphands, the medical supplies, the Parasite's step 4699) are advanced with the GM interface
  (`Instance.activity {:advance, ...}`), as `test/shiphand/infestation_test.exs` does; the Cyclopean Parasite's abilities are
  not fought (no encounter simulator strategy exists for the expedition: docs/community/instance-testing.md says "not simulated
  yet"). Positions are sent as ClientEntityCommand.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @position {4150.8, -724.1, -5382.8}
  @world 1232
  # Objective 1005 "Proceed onto the cargo ship" completes within 5 m of this point, the middle of its trigger volume (the event's
  # `centers`; 14.5 m ahead of the start, so the volume does not fire as the group zones in).
  @proceed {0.03, -499.88, 26.0}
  @cargo_bay {-57.87, -497.28, 139.00}
  @medbay_door {-34.41, -522.47, 87.21}
  @event 95
  @map 74
  # Warrior, Medic, Esper, Stalker, Spellslinger.
  @classes [1, 4, 3, 5, 7]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_infestation_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_infestation_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_infestation_listener)}
  end

  setup do
    on_exit(fn ->
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: for({class, n} <- Enum.with_index(@classes, 1), do: player("Infest", n, class))}
  end

  defp player(prefix, n, class, level \\ 20) do
    {x, y, z} = @position
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix = System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: class,
        level: level,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x + n * 2.0,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.oracle_sample(3, 25)
      |> TestClient.skip_oracle([:server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = loaded_keeping(client)
    # (the login's own ServerChangeWorld is not the one the tests wait for)
    %{client | inbox: Enum.reject(client.inbox, fn {op, _} -> op == :server_change_world end)}
  end

  # The finder's messages that come on the way are looked for later: the inbox is kept.
  defp loaded_keeping(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 60_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp invite(leader, member, member_name) do
    invite = PacketWriter.new() |> PacketWriter.write_wide_string(member_name) |> PacketWriter.write_wide_string("") |> PacketWriter.to_binary()
    leader = TestClient.send_packet(leader, :client_group_invite, invite)
    {member, <<group::little-64, _::bits>>} = TestClient.expect(member, :server_group_invite_received)

    response = PacketWriter.new() |> PacketWriter.write_uint64(group) |> PacketWriter.write_bits(1, 1) |> PacketWriter.write_uint32(0) |> PacketWriter.to_binary()
    member = TestClient.send_packet(member, :client_group_invite_response, response)
    {member, _} = TestClient.expect(member, :server_group_join)
    {leader, _} = TestClient.expect(leader, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {leader, member}
  end

  defp move(client, {x, y, z}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3({x, y, z})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_command, payload)
    Process.sleep(100)
    client
  end

  defp queue_payload(map_id, flags, roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(8, 5)
    |> PacketWriter.write_bits(1, 32)
    |> PacketWriter.write_bits(map_id, 32)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(flags, 32)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.to_binary()
  end

  defp role_response(roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(8, 5)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  defp bit(value), do: PacketWriter.new() |> PacketWriter.write_bits(value, 1) |> PacketWriter.to_binary()

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp until(fun, what) do
    Enum.find_value(1..150, fn _ -> fun.() || (Process.sleep(100) && nil) end) || flunk("timed out waiting for #{what}")
  end

  defp event(zone), do: Instance.scripts(zone, :public_events)[@event]

  defp objective(zone, id) do
    case event(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id, wanted),
    do: until(fn -> match?(%{status: ^wanted}, objective(zone, id)) end, "objective #{id} #{wanted}: #{inspect(objective(zone, id))}")

  defp advance(zone, id, n \\ 1), do: assert(:ok = Instance.activity(zone, {:advance, @event, id, n}))

  defp alive(zone, id) do
    zone
    |> Instance.creatures_in_range({0.0, 0.0, 0.0}, 100_000.0, false)
    |> Enum.filter(&(&1.entity.creature_id == id and &1.ai.state != :dead))
  end

  defp wait_count(zone, id, n), do: until(fn -> length(alive(zone, id)) >= n end, "#{n} of creature #{id}")

  defp kill_all(zone, id, killer) do
    for c <- alive(zone, id), do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)
  end

  test "five clients of mixed classes queue as a party for Infestation, are matched into it, run the mission and are paid", ctx do
    [p1 | others] = ctx.players
    leader = enter(ctx.port, p1)
    members = for p <- others, do: enter(ctx.port, p)

    {leader, members} =
      Enum.zip(members, others)
      |> Enum.reduce({leader, []}, fn {m, p}, {leader, acc} ->
        {leader, m} = invite(leader, m, p.character.name)
        {leader, acc ++ [m]}
      end)

    leader = TestClient.send_packet(leader, :client_matching_queue_party, queue_payload(@map, 0, 5))
    {leader, _} = TestClient.expect(leader, :server_matching_role_check_started)
    members = for m <- members, do: elem(TestClient.expect(m, :server_matching_role_check_started), 0)
    all = for c <- [leader | members], do: TestClient.send_packet(c, :client_matching_role_check_response, role_response(5))
    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_queue_join, 15_000), 0)
    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_match_ready, 15_000), 0)
    all = for c <- all, do: TestClient.send_packet(c, :client_matching_match_ready_response, bit(1))
    {first, <<joined::little-16>>} = TestClient.expect(hd(all), :server_matching_match_joined, 15_000)
    assert Bitwise.band(joined, 0x3FFF) == @map

    all =
      for c <- [first | tl(all)] do
        {c, @world} = change_world(c)
        c = loaded_keeping(c)
        {c, _} = TestClient.expect(c, :server_matching_match_entered, 15_000)
        c
      end

    _ = Instances.Manager.call(:list)
    ids = Enum.map(ctx.players, & &1.character.id)
    keys = for id <- ids, do: Enum.find_value(Instances.list(), &(Map.has_key?(&1.occupants, id) && &1.key))
    assert [{@world, instance_id}] = Enum.uniq(keys)
    zone = {@world, instance_id}
    killer = BezgelorCore.EntityId.player(hd(ids))
    for id <- ids, do: :ok = Instance.update_entity(zone, BezgelorCore.EntityId.player(id), &%{&1 | health: 1_000_000_000, max_health: 1_000_000_000})

    until(fn -> match?(%{status: :active}, event(zone)) end, "event 95")
    for id <- [1005, 4703], do: assert(%{status: :active} = objective(zone, id))

    # A few steps onto the ship (a walk, over the wire), then the vents.
    all = Enum.map(all, fn c -> move(c, @proceed) end)
    status(zone, 1005, :succeeded)
    status(zone, 228, :active)
    advance(zone, 228, 3)
    status(zone, 228, :succeeded)

    # Find the Medical Bay: entering the Cargo Bay brings the hull breaches and the trapped shiphands (simulated steps).
    status(zone, 1438, :active)
    all = Enum.map(all, fn c -> move(c, @cargo_bay) end)
    status(zone, 1007, :active)
    until(fn -> length(alive(zone, 36_844)) >= 1 and length(alive(zone, 36_852)) >= 1 end, "the first breach")
    advance(zone, 1007, 6)
    status(zone, 1007, :succeeded)
    advance(zone, 1006)

    # The bay is found at its door; the medical supplies; healing the contaminated shiphands (no attack on normal).
    all = Enum.map(all, fn c -> move(c, @medbay_door) end)
    status(zone, 1438, :succeeded)
    status(zone, 230, :active)
    advance(zone, 230)
    status(zone, 231, :active)
    advance(zone, 231, 4)

    # On the way back: the Lumbering Parasites (killed).
    status(zone, 229, :active)
    wait_count(zone, 22_669, 6)
    kill_all(zone, 22_669, killer)
    status(zone, 229, :succeeded)

    # The Cyclopean Parasite ends the mission.
    status(zone, 1500, :active)
    wait_count(zone, 26_833, 1)
    kill_all(zone, 26_833, killer)
    until(fn -> match?(%{status: :success}, event(zone)) end, "event 95 succeeded")

    # Everyone is told, paid, and the finder closes the run.
    all =
      for c <- all do
        {c, _} = TestClient.expect(c, :server_public_event_end, 30_000)
        {c, _} = TestClient.expect(c, :server_experience_gained, 30_000)
        {c, _} = TestClient.expect(c, :server_matching_match_finished, 30_000)
        c
      end

    assert map_size(event(zone).medals) == 5
    for p <- ctx.players, do: assert(BezgelorDb.Instances.lockouts(p.character.id) == [], "an expedition has no lockout")

    Enum.each(all, &TestClient.close/1)
  end

  test "a level 18 character is refused the finder's Infestation (the expedition is for 19 and up)", ctx do
    low = player("Lowbie", 9, 1, 18)
    client = enter(ctx.port, low)
    client = TestClient.send_packet(client, :client_matching_queue, queue_payload(@map, 0, 5))
    {client, <<result::little-16>>} = TestClient.expect(client, :server_matching_queue_result_announce, 15_000)
    assert Bitwise.band(result, 0x3F) == BezgelorWorld.Matching.Result.code(:level)
    assert BezgelorWorld.Matching.Core.queued_types(BezgelorWorld.Matching.Manager.state(), low.character.id) == []
    TestClient.close(client)
  end
end
