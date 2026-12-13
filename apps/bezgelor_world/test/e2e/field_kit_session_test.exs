defmodule BezgelorWorld.E2E.FieldKitSessionTest do
  @moduledoc """
  The Field Kit addon's channel over the real protocol (docs/design/field-kit.md): a headless client
  joins the ICComm channel as the addon does, a Game Master sets a quest up in one request (reset,
  level, add, to its giver) and files a bug, a player is refused the tester requests, and none of
  it puts a line in any chat tab. The same setup typed as `/c quest setup` gives the same result.
  Every server packet goes through the client oracle.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Authorization, BugReports, Characters, Realms}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @position {4150.8, -724.1, -5382.8}
  # Reporting for Duty, given by Commander Durek in sight of @position (Northern Wilds).
  @quest_id 3480

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_field_kit_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_field_kit_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_field_kit_listener)}
  end

  setup do
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 10)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)
    :ok
  end

  defp player(role) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    if role,
      do: {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Kit#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 2,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(port, p) do
    port
    |> TestClient.connect()
    |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  # What ICCommLib.JoinChannel("BezgelorFieldKit", Global) sends; the channel id the server gives.
  defp join(client) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 3)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string("BezgelorFieldKit")
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_ic_comm_channel_join, payload)
    {client, reply} = TestClient.expect(client, :server_ic_comm_channel_join)
    {:ok, 1, r} = PacketReader.read_bits(PacketReader.new(reply), 3)
    {:ok, channel_id, r} = PacketReader.read_bits(r, 64)
    {:ok, "BezgelorFieldKit", _} = PacketReader.read_wide_string(r)
    {client, channel_id}
  end

  # One request as the addon's channel:SendMessage sends it; the pushes before the reply, and the reply.
  defp ask(client, channel_id, id, op, args) do
    text = Jason.encode!(%{v: 1, id: id, op: op, args: args})

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(channel_id, 64)
      |> PacketWriter.write_bits(id, 32)
      |> PacketWriter.write_string(text)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_ic_comm_message, payload)
    {client, _ack} = TestClient.expect(client, :server_ic_comm_message_result)
    messages(client, channel_id, id, [])
  end

  defp messages(client, channel_id, id, pushes) do
    {client, payload} = TestClient.expect(client, :server_ic_comm_directed_message)
    {:ok, ^channel_id, r} = PacketReader.read_bits(PacketReader.new(payload), 64)
    {:ok, text, r} = PacketReader.read_string(r)
    {:ok, "Bezgelor", _} = PacketReader.read_wide_string(r)

    case Jason.decode!(text) do
      %{"re" => ^id} = reply -> {client, Enum.reverse(pushes), reply}
      %{"push" => _} = push -> messages(client, channel_id, id, [push | pushes])
    end
  end

  defp no_chat!(client) do
    {client, packets} = TestClient.collect(client, 300)
    refute Enum.any?(packets, fn {op, _} -> op in [:server_chat, :server_chat_accept] end)
    client
  end

  # Let the disconnect and the resulting presence changes finish using this test's database.
  defp close(client, player) do
    pid = BezgelorWorld.FieldKit.connection(player.character.id)
    ref = Process.monitor(pid)
    TestClient.close(client)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}, 10_000

    BezgelorWorld.TestHelpers.wait_until(fn ->
      not BezgelorWorld.Social.Presence.online?(player.character.id)
    end)

    BezgelorWorld.SocialCase.settle()
  end

  test "a player picks a running Challenge and can still report it after it ends", ctx do
    p = player(nil)
    client = ctx.port |> log_in(p) |> enter_world(p.character)
    {client, channel_id} = join(client)
    {client, [], hello} = ask(client, channel_id, 1, "hello", %{})
    assert %{"data" => %{"gm" => false}} = hello

    # Grinding Up Gronyx, one kill towards the first tier. Set up only this player.
    guid = BezgelorCore.EntityId.player(p.character.id)
    zone = {p.character.world_id, 1}
    assert :ok = Instance.activity(zone, {:challenge, guid, :unlock, 77, 1})
    assert :ok = Instance.activity(zone, {:challenge, guid, :activate, 77, 1})
    assert :ok = Instance.activity(zone, {:challenge, guid, :advance, 77, 1})
    {client, [], menu} = ask(client, channel_id, 2, "bug.context", %{"area" => "challenge"})
    assert [%{"id" => 77, "title" => title, "active" => true} | _] = menu["data"]["challenges"]

    args = %{"area" => "challenge", "challenge_id" => 77, "description" => "The count froze."}
    {client, [], filed} = ask(client, channel_id, 3, "bug.submit", args)
    assert %{"ok" => true, "data" => %{"report_id" => id}} = filed
    assert %{area: "challenge", source: "field_kit", quest_id: nil} = report = BugReports.get(id)

    assert %{"id" => 77, "title" => ^title, "active" => true, "count" => 1, "goal" => 3} =
             report.context["challenge"]

    {client, [], status} = ask(client, channel_id, 4, "bug.status", %{})

    assert [%{"id" => ^id, "target" => ^title, "category" => "Challenges"}] =
             status["data"]["reports"]

    assert :ok = Instance.activity(zone, {:challenge, guid, :abandon, 77, 1})
    {client, [], second} = ask(client, channel_id, 5, "bug.submit", args)
    assert %{"ok" => true, "data" => %{"report_id" => second_id}} = second
    ended = BugReports.get(second_id).context["challenge"]
    assert %{"id" => 77, "active" => false} = ended
    refute ended["count"]
    no_chat!(client) |> close(p)
  end

  test "a Game Master sets a quest up and files a bug through the Field Kit; nothing shows in chat",
       ctx do
    gm = player("Game Master")
    client = ctx.port |> log_in(gm) |> enter_world(gm.character)
    {client, channel_id} = join(client)

    {client, [], hello} = ask(client, channel_id, 1, "hello", %{"version" => "1.0.0"})

    assert %{
             "ok" => true,
             "data" => %{"gm" => true, "protocol" => 1, "ops" => %{"quest.setup" => true}}
           } = hello

    {client, [], info} = ask(client, channel_id, 2, "quest.info", %{"quest_id" => @quest_id})

    assert %{"ok" => true, "data" => %{"id" => @quest_id, "title" => title, "min_level" => min}} =
             info

    assert is_binary(title) and min >= 1

    setup = %{
      "quest_id" => @quest_id,
      "reset" => true,
      "level" => "min",
      "add" => true,
      "travel" => "giver"
    }

    {client, pushes, reply} = ask(client, channel_id, 3, "quest.setup", setup)

    assert Enum.map(pushes, &{&1["push"], &1["data"]["step"], &1["data"]["status"]}) == [
             {"setup.step", "reset", "done"},
             {"setup.step", "level", "done"},
             {"setup.step", "add", "done"},
             {"setup.step", "travel", "done"}
           ]

    assert %{
             "ok" => true,
             "data" => %{"quest_id" => @quest_id, "steps" => [_, _, _, _]},
             "lines" => [_ | _]
           } = reply

    # To the giver, in the same world: the loading screen and the move of any GM teleport there.
    # The channel stays open across it.
    {client, _} = TestClient.expect(client, :server_loading_screen, 30_000)
    {client, _} = TestClient.expect(client, :server_movement_control, 30_000)
    {client, _} = TestClient.collect(client, 1_000)
    client = TestClient.clear(client)

    {client, [], list} = ask(client, channel_id, 4, "quest.list", %{})
    assert %{"ok" => true, "data" => %{"quests" => quests}} = list
    assert Enum.any?(quests, &(&1["id"] == @quest_id))

    {client, [], filed} =
      ask(client, channel_id, 5, "bug.submit", %{
        "area" => "quest",
        "issue" => "didnt_count",
        "quest_id" => @quest_id,
        "description" => "Testing the wizard."
      })

    assert %{"ok" => true, "data" => %{"report_id" => report_id}} = filed
    assert %{source: "field_kit", quest_id: @quest_id, area: "quest"} = BugReports.get(report_id)

    # The quest tracker's entries on the quest now in the log: why, where (with a teleport for a
    # Game Master), and a report from the step with the server's own why answer.
    {client, [], why} =
      ask(client, channel_id, 6, "why.quest", %{
        "quest_id" => @quest_id,
        "objective" => 0,
        "details" => true
      })

    assert %{
             "ok" => true,
             "data" => %{"state" => "in_progress", "objectives" => [step], "details" => [_ | _]},
             "lines" => [_ | _]
           } = why

    assert %{"index" => 0, "counts" => _, "waiting" => [_ | _], "details" => [_ | _]} = step

    {client, [], where} = ask(client, channel_id, 7, "quest.where", %{"quest_id" => @quest_id})

    assert %{
             "ok" => true,
             "data" => %{
               "teleport" => true,
               "here" => true,
               "world_id" => 426,
               "position" => %{"x" => _}
             }
           } =
             where

    {client, [], from_tracker} =
      ask(client, channel_id, 8, "bug.submit", %{
        "area" => "quest",
        "issue" => "didnt_count",
        "quest_id" => @quest_id,
        "objective" => 0,
        "origin" => "tracker",
        "description" => "From the tracker."
      })

    assert %{"ok" => true, "data" => %{"report_id" => tracker_report}} = from_tracker

    assert %{"origin" => "tracker", "objective" => 0, "why" => [_ | _]} =
             BugReports.get(tracker_report).context["tracker"]

    client = no_chat!(client)

    # The same setup typed: /c quest setup arrives as ClientCheat and answers in chat.
    payload =
      PacketWriter.new()
      |> PacketWriter.write_wide_string("quest setup #{@quest_id} reset add")
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_cheat, payload)
    {client, packets} = TestClient.collect(client, 1_500)
    assert Enum.count(packets, fn {op, _} -> op == :server_chat end) >= 2

    close(client, gm)
  end

  # The owner's second client test: the addon joined during the loading screen, four seconds
  # before ClientEnteredWorld. The answer goes at once (the client keeps it whatever the world
  # state, docs/research/2026-10-22-addon-channel.md); the hello is answered before world entry,
  # and the same channel still answers after it.
  test "a join sent while the world loads opens the channel; hello before and after world entry",
       ctx do
    p = player("Game Master")
    client = log_in(ctx.port, p)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)

    {client, channel_id} = join(client)
    {client, [], hello} = ask(client, channel_id, 1, "hello", %{"version" => "1.0.0"})
    assert %{"ok" => true, "data" => %{"gm" => true, "character" => name}} = hello
    assert name == p.character.name

    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    {client, [], status} = ask(client, channel_id, 2, "bug.status", %{})
    assert %{"ok" => true, "data" => %{"reports" => []}} = status
    assert BezgelorWorld.FieldKit.connection(p.character.id) != nil

    no_chat!(client) |> close(p)
  end

  # bez-9l2w: the client sends the join once per session, so the reply is sent again (unchanged)
  # until the client's first message on the channel. Over the real socket: the second copy
  # arrives about a second after the first and goes through the client's own handler like the
  # first; after the hello no more copies come.
  test "the join reply is sent again until the client speaks, and not after", ctx do
    p = player("Game Master")
    client = ctx.port |> log_in(p) |> enter_world(p.character)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 3)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string("BezgelorFieldKit")
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_ic_comm_channel_join, payload)
    {client, first} = TestClient.expect(client, :server_ic_comm_channel_join)
    {client, again} = TestClient.expect(client, :server_ic_comm_channel_join, 5_000)
    assert again == first

    if BezgelorProtocol.ClientOracle.available?() do
      assert {:ok, %{"ready" => 1, "callbacks" => [%{"result" => 5}]}} =
               BezgelorProtocol.ClientOracle.ic_channel(
                 :server_ic_comm_channel_join,
                 again,
                 1,
                 "BezgelorFieldKit"
               )
    end

    {:ok, 1, r} = PacketReader.read_bits(PacketReader.new(first), 3)
    {:ok, channel_id, _} = PacketReader.read_bits(r, 64)
    {client, [], %{"ok" => true}} = ask(client, channel_id, 1, "hello", %{"version" => "1.1.2"})

    # The copy due at three seconds, and the one at eight, are not sent.
    {client, packets} = TestClient.collect(client, 3_000)
    refute Enum.any?(packets, fn {op, _} -> op == :server_ic_comm_channel_join end)
    close(client, p)
  end

  test "a player is refused the tester requests and keeps the bug tools", ctx do
    p = player(nil)
    client = ctx.port |> log_in(p) |> enter_world(p.character)
    {client, channel_id} = join(client)

    {client, [], hello} = ask(client, channel_id, 1, "hello", %{})

    assert %{"data" => %{"gm" => false, "ops" => %{"bug.submit" => true, "quest.setup" => false}}} =
             hello

    {client, [], refused} =
      ask(client, channel_id, 2, "quest.setup", %{"quest_id" => @quest_id, "add" => true})

    assert %{"ok" => false, "error" => %{"code" => "forbidden", "permission" => "quests.modify"}} =
             refused

    {client, [], status} = ask(client, channel_id, 3, "bug.status", %{})
    assert %{"ok" => true, "data" => %{"reports" => []}} = status

    # Why and where for a quest the player does not have: why they can or cannot take it, and its
    # giver for the map pin. No teleport is offered, and one asked for anyway is refused.
    {client, [], why} =
      ask(client, channel_id, 4, "why.quest", %{"quest_id" => @quest_id, "details" => true})

    assert %{"ok" => true, "data" => %{"state" => "not_taken", "details" => nil}} = why

    {client, [], where} = ask(client, channel_id, 5, "quest.where", %{"quest_id" => @quest_id})

    assert %{
             "ok" => true,
             "data" => %{
               "kind" => "giver",
               "teleport" => false,
               "teleport_op" => "tp.quest",
               "position" => %{"x" => _}
             }
           } = where

    {client, [], refused} = ask(client, channel_id, 6, "tp.quest", %{"quest_id" => @quest_id})

    assert %{
             "ok" => false,
             "error" => %{"code" => "forbidden", "permission" => "characters.teleport"}
           } = refused

    no_chat!(client) |> close(p)
  end
end
