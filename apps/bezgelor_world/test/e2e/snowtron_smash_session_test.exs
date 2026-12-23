defmodule BezgelorWorld.E2E.SnowtronSmashSessionTest do
  @moduledoc """
  Winterfest's Snowtron Smash as a player gets it, over a real TCP session with the client's own messages, in both
  capitals (public events 733 in Illium and 776 in Thayd):

    * a player who stands in the ring when the run starts is handed Toss Snowball (Spell4 80191) on the tracker line
      "Toss Snowballs at a piloted Snowtron 9000" (ServerQuestSpellShortcut, reason 3, objective 4809 / 4869);
    * the button's press (ClientCastObjectiveAbility, no target, the point on the ground the player aimed at) takes a
      point off the Snowtron's meter, and the client is told;
    * a player who comes in while the run is on gets the button too, and their snowball counts.

  Nothing here calls the spell's or the Snowtron's script: a button that never comes fails the test.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{PacketReader, TcpListener}
  alias BezgelorWorld.{LiveEvents, TestClient, TestHelpers}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 400_000

  @toss_snowball 80_191
  # ServerQuestSpellShortcut's reason for a public event objective.
  @event_objective 3

  @illium %{
    world: 22,
    zone: 2191,
    faction: 166,
    event: 733,
    throwing: 4809,
    pilot: 4868,
    snowtron: 70_852,
    at: {-3063.23, -908.0, -704.57}
  }
  @thayd %{
    world: 51,
    zone: 122,
    faction: 167,
    event: 776,
    throwing: 4869,
    pilot: 4870,
    snowtron: 70_853,
    at: {3741.75, -842.463257, -1951.880005}
  }

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_snowtron_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_snowtron_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_snowtron_listener)}
  end

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}

    on_exit(fn ->
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)

    :ok = LiveEvents.override("winterfest", :on)
  end

  for {name, city} <- [{"Illium", @illium}, {"Thayd", @thayd}] do
    @city city
    test "#{name}: the button comes with the run, a throw lowers the meter, and a latecomer has it too",
         %{port: port} do
      city = @city
      zone = capital(city)

      {first, first_id} = enter(port, city, {4.0, 0.0, 3.0})
      assert :ok = Instance.activity(zone, {:start, city.event, :gm})

      first = await_button(first, city, "the player in the ring as the run started")
      first = throw_snowball(first, 1, city)
      first = await_hits(first, city, 1, "the first player's snowball")
      assert [^first_id] = throwers(zone, city)

      {second, second_id} = enter(port, city, {-4.0, 0.0, 3.0})
      second = await_button(second, city, "the player who came in during the run")
      second = throw_snowball(second, 1, city)
      second = await_hits(second, city, 2, "the latecomer's snowball")
      assert Enum.sort([first_id, second_id]) == throwers(zone, city)

      TestClient.close(first)
      TestClient.close(second)
    end
  end

  # The capital's open-world instance with its captured spawns, and the festival's Snowtron standing in it.
  defp capital(%{world: world} = city) do
    pid =
      case List.keyfind(InstanceSupervisor.list_instances_for_zone(world), 1, 0) do
        {1, pid} ->
          pid

        nil ->
          {:ok, pid} = InstanceSupervisor.start_instance(world, 1, %{id: world, name: "Capital"})
          on_exit(fn -> InstanceSupervisor.stop_instance(world, 1) end)
          pid
      end

    :sys.get_state(pid, 180_000)

    TestHelpers.wait_until(
      fn ->
        {world, 1}
        |> Instance.creatures_in_range(city.at, 3.0, true)
        |> Enum.any?(&(&1.entity.creature_id == city.snowtron))
      end,
      20_000
    )

    {world, 1}
  end

  defp enter(port, city, {dx, dy, dz}) do
    {x, y, z} = city.at

    {account, character} =
      account_with_character(
        level: 11,
        class: 1,
        faction_id: city.faction,
        world_id: city.world,
        world_zone_id: city.zone,
        location_x: x + dx,
        location_y: y + dy,
        location_z: z + dz
      )

    session_key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(session_key))

    {client, _} =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])
      |> TestClient.hello_realm(account.id, session_key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    client = TestClient.send_packet(client, :client_character_select, <<character.id::little-64>>)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<city.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)

    assert {:ok, _} = Instance.get_entity({city.world, 1}, EntityId.player(character.id))
    {client, character.id}
  end

  # The press as the client sends it for a ground-aimed spell: no target, and the point under the reticle.
  defp throw_snowball(client, cast_id, city) do
    TestClient.send_packet(
      client,
      :client_cast_objective_ability,
      Wire.cast_objective_ability(cast_id, @toss_snowball, 0, city.at)
    )
  end

  defp await_button(client, city, who) do
    button = {@toss_snowball, @event_objective, city.throwing, 1}

    await(client, :server_quest_spell_shortcut, &(shortcut(&1) == button), fn seen ->
      "no Toss Snowball button on objective #{city.throwing} for #{who}; shortcuts sent: " <>
        inspect(Enum.map(seen, &shortcut/1))
    end)
  end

  defp await_hits(client, city, hits, what) do
    wanted? = fn data ->
      {id, left, max} = objective_update(data)
      id == city.pilot and max > 0 and max - left == hits
    end

    await(client, :server_public_event_objective_update, wanted?, fn seen ->
      "#{what} did not lower the meter to #{hits} below its maximum; updates of #{city.pilot} (left, maximum): " <>
        inspect(for d <- seen, {id, l, m} = objective_update(d), id == city.pilot, do: {l, m})
    end)
  end

  # Read until a packet of `opcode` matches; `message` gets the ones that did not.
  defp await(client, opcode, wanted?, message, deadline \\ now() + 12_000) do
    payloads = for {^opcode, payload} <- client.inbox, do: payload

    cond do
      Enum.any?(payloads, wanted?) ->
        client

      now() >= deadline ->
        flunk(message.(payloads))

      true ->
        {client, _} = TestClient.collect(client, 250)
        await(client, opcode, wanted?, message, deadline)
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp shortcut(data) do
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
    {:ok, source, reader} = PacketReader.read_uint32(reader)
    {:ok, add, _} = PacketReader.read_bits(reader, 1)
    {spell, reason, source, add}
  end

  defp objective_update(data) do
    {:ok, id, reader} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, _status, reader} = PacketReader.read_bits(reader, 32)
    {:ok, count, reader} = PacketReader.read_bits(reader, 32)
    {:ok, dynamic_max, _} = PacketReader.read_bits(reader, 32)
    {id, count, dynamic_max}
  end

  # The characters whose snowballs the event has credited.
  defp throwers(zone, city) do
    %{contributions: contributions} = Instance.scripts(zone, :public_events)[city.event]
    Enum.sort(for {id, points} <- contributions, points > 0, do: id)
  end
end
