defmodule BezgelorWorld.E2E.EventSessionTest do
  @moduledoc """
  Public events and challenges over the wire with `BezgelorWorld.TestClient`
  (every packet checked by the real client's parser), in Northern Wilds:

    * the Dominion Ultrabot (event 154): a player arriving at Camp Icefury
      joins the event (ServerPublicEventStart), kills the Ultrabot, the
      objective succeeds, the event ends (ServerPublicEventEnd) and the
      reward arrives (experience);
    * challenges: Rootbrute Slayer (105) unlocks on entering Northern Wilds
      and starts from the client (ClientChallengeChoice Activate); Grinding Up
      Gronyx (77) reaches bronze, silver and gold (TierAchieved, Completed)
      with its reward.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 300_000

  # Camp Icefury, next to the Dominion Ultrabot (Creature2 12526).
  @icefury {4392.0, -699.0, -5135.0}
  @ultrabot 12_526

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_event_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_event_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_event_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    email = "e2eevent#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, account: account, email: email, session_key: session_key, realm: realm}
  end

  defp character(ctx, {x, y, z}) do
    {:ok, character} =
      Characters.create_character(ctx.account.id, %{
        realm_id: ctx.realm.id,
        name: "Eventful#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    character
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character, zone_id) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<zone_id::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  # ClientChallengeChoice: ChallengeId 14, Choice 5, Data 32.
  defp choice(client, id, choice) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(id, 14)
      |> PacketWriter.write_bits(choice, 5)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_challenge_choice, payload)
  end

  # ServerChallengeResult: Id 14, Result 5, Data 32.
  defp expect_result(client, id, result) do
    {client, payload} = TestClient.expect(client, :server_challenge_result, 30_000)
    <<bits::little-integer-size(56)>> = binary_part(payload <> <<0, 0, 0, 0, 0, 0, 0>>, 0, 7)
    got_id = Bitwise.band(bits, 0x3FFF)
    got_result = Bitwise.band(Bitwise.bsr(bits, 14), 0x1F)
    data = Bitwise.band(Bitwise.bsr(bits, 19), 0xFFFF_FFFF)

    if {got_id, got_result} == {id, result},
      do: {client, data},
      else: expect_result(client, id, result)
  end

  test "Dominion Ultrabot: join at Camp Icefury, kill it, the event ends with a reward", ctx do
    character = character(ctx, @icefury)

    client =
      ctx
      |> log_in()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])
      |> enter_world(character, 647)

    player = BezgelorCore.EntityId.player(character.id)
    :ok = BezgelorWorld.Zone.Instance.update_entity({426, 1}, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})

    # The proximity start: the player stands by the Ultrabot.
    {client, start} = TestClient.expect(client, :server_public_event_start, 30_000)
    <<first::little-16, _::binary>> = start
    assert Bitwise.band(first, 0x3FFF) == 154

    bot =
      Enum.find_value(1..30, fn _ ->
        Process.sleep(100)

        BezgelorWorld.CreatureManager.get_creatures_in_range(426, @icefury, 80.0)
        |> Enum.find(&(&1.entity.creature_id == @ultrabot))
      end)

    assert bot, "no Ultrabot at Camp Icefury"
    client = TestClient.send_packet(client, :client_entity_select, <<bot.entity.guid::little-32>>)
    client = chat(client, "!script damage 100")

    {client, _} = TestClient.expect(client, :server_public_event_objective_status_update, 60_000)
    {client, _} = TestClient.expect(client, :server_public_event_end, 60_000)
    {client, _} = TestClient.expect(client, :server_experience_gained, 30_000)

    assert %{154 => %{status: :success}} = BezgelorWorld.Zone.Instance.scripts({426, 1}, :public_events)
    TestClient.close(client)
  end

  test "challenges: unlock on entry, start from the client, bronze, silver and gold with the reward", ctx do
    character = character(ctx, {4150.8, -724.1, -5382.8})

    client =
      ctx
      |> log_in()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])
      |> enter_world(character, 647)

    # Entering Northern Wilds (zone 35 is a parent of Landing Site 647) unlocks Rootbrute Slayer.
    {client, _} = expect_result(client, 105, 0)

    client = choice(client, 105, 1)
    {client, _} = expect_result(client, 105, 1)
    client = choice(client, 105, 2)
    {client, _} = expect_result(client, 105, 3)

    # Grinding Up Gronyx (tiers 3, 6, 8), started and advanced by GM commands.
    client = chat(client, "!challenge unlock 77")
    {client, _} = expect_result(client, 77, 0)
    client = chat(client, "!challenge start 77")
    {client, _} = expect_result(client, 77, 1)

    client = chat(client, "!challenge advance 77 3")
    {client, 0} = expect_result(client, 77, 9)
    client = chat(client, "!challenge advance 77 3")
    {client, 1} = expect_result(client, 77, 9)
    client = chat(client, "!challenge advance 77 2")
    # Completed carries the tier 0-based, like TierAchieved: 2 is gold (#1816).
    {client, 2} = expect_result(client, 77, 8)
    {client, _} = TestClient.expect(client, :server_experience_gained, 30_000)

    assert eventually(fn -> match?(%{completion_count: 1, best_tier: 3}, BezgelorDb.Challenges.load(character.id)[77]) end)
    TestClient.close(client)
  end

  defp eventually(fun, n \\ 50) do
    Enum.find_value(1..n, fn _ ->
      Process.sleep(100)
      fun.()
    end)
  end
end
