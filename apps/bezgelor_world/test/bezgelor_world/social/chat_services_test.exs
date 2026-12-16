defmodule BezgelorWorld.Social.ChatServicesTest do
  @moduledoc """
  Whispers, custom channels, Trade and Nexus, mutes, the chat log and GM
  whispers through the running services (real characters, fake connections).
  """
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.SocialCase

  alias BezgelorDb.{ChatChannels, ChatModeration, Friendships}
  alias BezgelorProtocol.Packets.World.Chat.{ServerChat, ServerChatAccept}
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P
  alias BezgelorWorld.Social.{Chat, Friends, Moderation, Presence, Whisper}

  @moduletag :database

  setup do
    start_db()
    a = create_character("Alfa")
    b = create_character("Bravo")
    c = create_character("Charlie")
    login(a, :a)
    login(b, :b)
    login(c, :c)
    for tag <- [:a, :b, :c], do: packets(tag)
    {:ok, a: a, b: b, c: c}
  end

  defp record(c), do: Presence.get(c.id)

  defp whisper(sender, to_name, text, opts \\ []) do
    Whisper.send_whisper(record(sender), %{
      to_name: to_name,
      to_realm: "",
      message: text,
      formats: [],
      chat_message_id: opts[:id] || 7,
      account_whisper: opts[:account] || false
    })
  end

  describe "login" do
    test "a player joins Zone, Trade and Nexus and learns its zone", %{a: a} do
      logout(a, nil)
      login(a, :a2, %{world_id: 426, world_zone_id: 647})

      assert expect(:a2, :server_chat_zone_change) == encode(%P.ZoneChange{world_zone_id: 647})

      joins = for {:server_chat_join, data} <- packets(:a2), do: data
      assert length(joins) == 3

      assert encode(%P.Join{channel_id: 9, chat_id: Chat.zone_chat_id(426), name: "Zone", member_count: 0}) in joins
      assert Chat.realm_channel(:trade) && Chat.realm_channel(:nexus)
    end

    test "moving to another world leaves the old zone channel and joins the new one", %{a: a} do
      conn = Presence.connection(a.id)

      Presence.online(%{
        (Map.take(record(a), [:character_id, :account_id, :name, :faction, :race, :class, :sex, :path, :level, :guid]))
        | character_id: a.id
      }
      |> Map.merge(%{world_id: 77, instance_id: 1, world_zone_id: 500, connection: conn}))

      settle()
      ops = for {op, _} <- packets(:a), do: op
      assert :server_chat_leave in ops
      assert :server_chat_join in ops
    end
  end

  describe "whispers" do
    test "both ways: the recipient gets the line, the sender an accept naming the recipient", %{a: a, b: b} do
      assert [accept] = whisper(a, b.name, "hello there", id: 12)

      assert %ServerChatAccept{chat_message_id: 12, sender_name: name} = accept
      assert name == b.name

      assert expect(:b, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 6,
                 from_realm_id: 1,
                 from_id: a.id,
                 from_name: a.name,
                 text: "hello there"
               })

      # b replies
      assert [%ServerChatAccept{sender_name: back}] = whisper(b, a.name, "hi!")
      assert back == a.name
      assert expect(:a, :server_chat) ==
               encode(%ServerChat{channel_type: 6, from_realm_id: 1, from_id: b.id, from_name: b.name, text: "hi!"})
    end

    test "names are matched without regard to case", %{a: a, b: b} do
      assert [%ServerChatAccept{}] = whisper(a, String.upcase(b.name), "x")
    end

    test "across factions, both ways: the recipient gets the line and can reply", %{a: a} do
      enemy = create_character("Enemy", %{race: 4, faction_id: 167})
      login(enemy, :e)
      packets(:e)
      assert record(enemy).faction != record(a).faction

      assert [%ServerChatAccept{sender_name: name}] = whisper(a, enemy.name, "well met")
      assert name == enemy.name

      assert expect(:e, :server_chat) ==
               encode(%ServerChat{channel_type: 6, from_realm_id: 1, from_id: a.id, from_name: a.name, text: "well met"})

      assert [%ServerChatAccept{sender_name: back}] = whisper(enemy, a.name, "and you")
      assert back == a.name

      assert expect(:a, :server_chat) ==
               encode(%ServerChat{channel_type: 6, from_realm_id: 1, from_id: enemy.id, from_name: enemy.name, text: "and you"})
    end

    test "across factions the other limits still hold: ignore, invisible, offline", %{a: a} do
      enemy = create_character("Enemy", %{race: 4, faction_id: 167})
      login(enemy, :e)
      Friends.add_by_name(enemy.id, a.name, "", 1, nil)
      settle()
      packets(:e)

      assert [%ServerChatAccept{}] = whisper(a, enemy.name, "unheard")
      assert packets(:e) == []

      Friends.set_presence(enemy.id, 3)
      settle()
      assert [%P.WhisperFail{}] = whisper(a, enemy.name, "x")
    end

    test "to an offline player, an unknown name or yourself: whisper fail", %{a: a, b: b} do
      offline = create_character("Delta")

      for name <- [offline.name, "Nobodyatall", a.name] do
        assert [%P.WhisperFail{recipient: ^name, chat_message_id: 7, account_whisper: false}] = whisper(a, name, "x")
      end

      assert packets(:b) == []
      _ = b
    end

    test "a failed whisper is logged at info with its reason and the names, so it can be counted", %{a: a} do
      offline = create_character("Delta")
      # The test config logs warnings and above only.
      previous = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous) end)

      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          assert [%P.WhisperFail{}] = whisper(a, offline.name, "x")
          assert [%P.WhisperFail{}] = whisper(a, a.name, "x")
        end)

      assert log =~ "[Whisper] failed reason=offline from=#{a.name} to=#{offline.name}"
      assert log =~ "[Whisper] failed reason=self from=#{a.name} to=#{a.name}"
    end

    test "a player who ignores the sender receives nothing, the sender sees nothing different", %{a: a, b: b} do
      Friends.add_by_name(b.id, a.name, "", 1, nil)
      settle()
      packets(:b)

      assert [%ServerChatAccept{sender_name: name}] = whisper(a, b.name, "you can't hear me")
      assert name == b.name
      assert packets(:b) == []
    end

    test "whispering someone you ignore yourself still reaches them", %{a: a, b: b} do
      Friends.add_by_name(a.id, b.name, "", 1, nil)
      settle()
      packets(:b)
      assert [%ServerChatAccept{}] = whisper(a, b.name, "grr")
      assert expect(:b, :server_chat) ==
               encode(%ServerChat{channel_type: 6, from_realm_id: 1, from_id: a.id, from_name: a.name, text: "grr"})
    end

    test "an away recipient with a message answers automatically", %{a: a, b: b} do
      Friends.set_auto_response(b.id, "gone fishing", "raiding")
      Friends.set_presence(b.id, 1)
      settle()
      packets(:a)
      packets(:b)

      whisper(a, b.name, "you there?")

      assert expect(:a, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 6,
                 auto_response: true,
                 from_realm_id: 1,
                 from_id: b.id,
                 from_name: b.name,
                 presence_state: 1,
                 text: "gone fishing"
               })

      Friends.set_presence(b.id, 2)
      settle()
      packets(:a)
      whisper(a, b.name, "now?")
      assert expect(:a, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 6,
                 auto_response: true,
                 from_realm_id: 1,
                 from_id: b.id,
                 from_name: b.name,
                 presence_state: 2,
                 text: "raiding"
               })
    end

    test "an invisible player can't be whispered unless it lists the sender as a friend", %{a: a, b: b} do
      Friends.set_presence(b.id, 3)
      settle()
      assert [%P.WhisperFail{}] = whisper(a, b.name, "x")

      {:ok, _} = Friendships.put(b.id, a.id, 0)
      logout(b, Presence.connection(b.id))
      login(b, :b)
      Friends.set_presence(b.id, 3)
      settle()
      assert [%ServerChatAccept{}] = whisper(a, b.name, "x")
    end

    test "empty and over-long text, and throttling", %{a: a, b: b} do
      assert [%P.Result{channel_id: 6, result: 17, chat_message_id: 7}] = whisper(a, b.name, "   ")
      assert [%P.Result{result: 17}] = whisper(a, b.name, String.duplicate("x", 501))

      results =
        for _ <- 1..12 do
          case whisper(a, b.name, "spam") do
            [%ServerChatAccept{}] -> :ok
            [%P.Result{result: 6}] -> :throttled
          end
        end

      assert :throttled in results
      assert Enum.count(results, &(&1 == :ok)) <= 10
    end

    test "account whispers need an account friendship", %{a: a, b: b} do
      assert [%P.WhisperFail{account_whisper: true}] = whisper(a, b.name, "x", account: true)

      {:ok, _} = BezgelorDb.AccountFriends.create(a.account_id, b.account_id)
      assert [%ServerChatAccept{}] = whisper(a, b.name, "x", account: true)
      assert expect(:b, :server_chat)
    end

    test "formats ride along", %{a: a, b: b} do
      formats = [%{type: 4, start: 0, stop: 3, model: {:item_id, 99}}]

      Whisper.send_whisper(record(a), %{
        to_name: b.name,
        to_realm: "",
        message: "[I] sword",
        formats: formats,
        chat_message_id: 1,
        account_whisper: false
      })

      assert expect(:b, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 6,
                 from_realm_id: 1,
                 from_id: a.id,
                 from_name: a.name,
                 text: "[I] sword",
                 formats: formats
               })
    end
  end

  describe "custom channels" do
    test "join creates the channel, the creator owns it; others join, talk and list", %{a: a, b: b} do
      Chat.join(a.id, 18, "Tanks", "", 1)
      settle()
      join = expect(:a, :server_chat_join)
      assert <<_::binary>> = join
      [channel] = Chat.channels()
      assert channel.name == "Tanks"
      assert channel.owner == a.id
      assert channel.members == %{a.id => 1}
      assert Chat.channels_of(a.id) == [channel.id]

      Chat.join(b.id, 18, "tanks", "", 2)
      settle()
      assert expect(:b, :server_chat_join) ==
               encode(%P.Join{channel_id: 18, chat_id: channel.id, name: "Tanks", member_count: 2, flags: 0, order: 2})

      # a line from a reaches b with the channel's chat id
      assert :ok = Chat.send_text(record(a), 18, channel.id, "pull now", [])

      assert expect(:b, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 18,
                 chat_id: channel.id,
                 from_realm_id: 1,
                 from_id: a.id,
                 from_name: a.name,
                 text: "pull now"
               })

      assert packets(:a) |> Enum.filter(fn {op, _} -> op == :server_chat end) == []

      Chat.list(b.id, channel.id)
      settle()
      assert expect(:b, :server_chat_list) ==
               encode(%P.MemberList{channel_id: 18, chat_id: channel.id, members: Enum.sort([{a.name, 1}, {b.name, 0}])})
    end

    test "errors come as join results and chat results", %{a: a, b: b} do
      Chat.join(a.id, 18, "Locked", "pw", 1)
      settle()
      packets(:a)

      Chat.join(b.id, 18, "Locked", "wrong", 1)
      settle()
      assert expect(:b, :server_chat_join_result) == encode(%P.JoinResult{channel_id: 18, name: "Locked", result: 2})

      Chat.join(a.id, 18, "Locked", "pw", 1)
      settle()
      assert expect(:a, :server_chat_join_result) == encode(%P.JoinResult{channel_id: 18, name: "Locked", result: 12})

      Chat.join(a.id, 18, "no!", "", 1)
      settle()
      assert expect(:a, :server_chat_join_result) == encode(%P.JoinResult{channel_id: 18, name: "no!", result: 13})

      [channel] = Chat.channels()
      Chat.kick(b.id, channel.id, a.name)
      settle()
      assert expect(:b, :server_chat_result) ==
               encode(%P.Result{channel_id: 18, chat_id: channel.id, result: 14})

      assert {:error, :not_member} = Chat.send_text(record(b), 18, channel.id, "x", [])
      assert {:error, :doesnt_exist} = Chat.send_text(record(b), 18, 999_999, "x", [])
    end

    test "owner powers: moderator, mute, kick, owner, password", %{a: a, b: b, c: c} do
      for {x, order} <- [{a, 1}, {b, 2}, {c, 3}], do: Chat.join(x.id, 18, "Raid", "", order)
      settle()
      [channel] = Chat.channels()
      for tag <- [:a, :b, :c], do: packets(tag)

      Chat.moderator(a.id, channel.id, b.name, true)
      settle()
      assert expect(:c, :server_chat_action) ==
               encode(%P.Action{channel_id: 18, chat_id: channel.id, actor: a.name, acted_on: b.name, action: 2})

      assert expect(:b, :server_chat_flag) == encode(%P.Flag{channel_id: 18, chat_id: channel.id, flags: 2})

      # the moderator mutes c; c can't speak
      Chat.mute(b.id, channel.id, c.name, true)
      settle()
      assert {:error, :no_speaking} = Chat.send_text(record(c), 18, channel.id, "x", [])
      assert :ok = Chat.send_text(record(b), 18, channel.id, "x", [])

      # the owner passes ownership to b, then b kicks c
      Chat.owner(a.id, channel.id, b.name)
      Chat.kick(b.id, channel.id, c.name)
      settle()
      [after_] = Chat.channels()
      assert after_.owner == b.id
      refute Map.has_key?(after_.members, c.id)
      assert Chat.channels_of(c.id) == []
      assert Enum.any?(packets(:c), fn {op, _} -> op == :server_chat_leave end)

      Chat.password(b.id, channel.id, "secret")
      settle()
      assert ChatChannels.get_by_name(18, "Raid").password == "secret"
    end

    test "leaving; the last one out closes the channel", %{a: a, b: b} do
      Chat.join(a.id, 18, "Brief", "", 1)
      Chat.join(b.id, 18, "Brief", "", 2)
      settle()
      [channel] = Chat.channels()
      packets(:a)

      Chat.leave(b.id, channel.id)
      settle()
      assert expect(:b, :server_chat_leave) ==
               encode(%P.Leave{channel_id: 18, chat_id: channel.id, reason: 0})

      Chat.leave(a.id, channel.id)
      settle()
      assert Chat.channels() == []
      assert ChatChannels.get_by_name(18, "Brief") == nil
    end

    test "channels and members survive a restart of the service, and rejoin at login", %{a: a, b: b} do
      Chat.join(a.id, 18, "Keeper", "", 3)
      Chat.join(b.id, 18, "Keeper", "", 4)
      settle()

      Chat.reload()
      [channel] = Chat.channels()
      assert channel.name == "Keeper"
      assert channel.owner == a.id
      assert map_size(channel.members) == 2

      logout(a, Presence.connection(a.id))
      login(a, :a3)
      joins = for {:server_chat_join, data} <- packets(:a3), do: data

      assert encode(%P.Join{channel_id: 18, chat_id: channel.id, name: "Keeper", member_count: 2, flags: 1, order: 3}) in
               joins
    end

    test "the channel limit", %{a: a} do
      Application.put_env(:bezgelor_world, :social, max_custom_channels: 2)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :social) end)

      for name <- ["One", "Two", "Three"], do: Chat.join(a.id, 18, name, "", 1)
      settle()
      assert length(Chat.channels_of(a.id)) == 2
      assert expect(:a, :server_chat_join_result) == encode(%P.JoinResult{channel_id: 18, name: "Three", result: 23})
    end
  end

  describe "trade and nexus" do
    test "reach everyone online except the sender; ignoring players don't hear", %{a: a, b: b, c: c} do
      trade = Chat.realm_channel(:trade)
      nexus = Chat.realm_channel(:nexus)
      assert trade && nexus && trade != nexus

      Friends.add_by_name(c.id, a.name, "", 1, nil)
      settle()
      for tag <- [:a, :b, :c], do: packets(tag)

      assert :ok = Chat.send_text(record(a), 11, trade, "WTS sword", [])

      assert expect(:b, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 11,
                 chat_id: trade,
                 from_realm_id: 1,
                 from_id: a.id,
                 from_name: a.name,
                 text: "WTS sword"
               })

      assert packets(:c) == []
      assert packets(:a) == []

      assert {:error, :doesnt_exist} = Chat.send_text(record(a), 11, 12345, "x", [])
      assert :ok = Chat.send_text(record(b), 33, nexus, "hello nexus", [])
      assert expect(:a, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 33,
                 chat_id: nexus,
                 from_realm_id: 1,
                 from_id: b.id,
                 from_name: b.name,
                 text: "hello nexus"
               })
    end

    test "players of the other faction hear it flagged cross-faction", %{a: a} do
      enemy = create_character("Enemy", %{race: 4, faction_id: 167})
      login(enemy, :e)
      packets(:e)
      trade = Chat.realm_channel(:trade)

      Chat.send_text(record(a), 11, trade, "hi", [])

      assert expect(:e, :server_chat) ==
               encode(%ServerChat{
                 channel_type: 11,
                 chat_id: trade,
                 from_realm_id: 1,
                 from_id: a.id,
                 from_name: a.name,
                 text: "hi",
                 cross_faction: true
               })
    end
  end

  describe "moderation" do
    test "a mute refuses lines, tells the player, and ends by itself", %{a: a, b: b} do
      assert :ok = Moderation.check(a.id, a.account_id)

      {:ok, mute} = Moderation.mute(%{character_id: a.id, account_id: a.account_id, minutes: 30, reason: "spam"})
      assert {:muted, %{reason: "spam", until: %DateTime{}}} = Moderation.check(a.id, a.account_id)
      assert expect(:a, :server_chat) ==
               encode(ServerChat.system(Moderation.describe(%{until: mute.expires_at, reason: "spam"})))

      packets(:a)
      assert [%P.Result{channel_id: 6, result: 21, chat_message_id: 7} | _] = whisper(a, b.name, "hello")
      assert packets(:b) == []

      assert {:ok, _} = Moderation.lift(mute.id, nil)
      assert :ok = Moderation.check(a.id, a.account_id)
      assert [%ServerChatAccept{}] = whisper(a, b.name, "hello again")
    end

    test "an account-wide mute silences the account's other characters", %{a: a} do
      sibling = create_character("Sibling") |> then(&%{&1 | account_id: a.account_id})
      {:ok, _} = Moderation.mute(%{character_id: a.id, account_id: a.account_id, account_wide: true})
      assert {:muted, _} = Moderation.check(sibling.id, a.account_id)
      assert :ok = Moderation.check(sibling.id, nil)
    end

    test "an expired mute no longer applies", %{a: a} do
      past = DateTime.utc_now() |> DateTime.add(-5, :second)
      table = BezgelorWorld.Social.Tables.table(:mutes)
      :ets.insert(table, {{:character, a.id}, %{id: 1, until: past, reason: nil}})
      assert :ok = Moderation.check(a.id, nil)
      :ets.delete(table, {:character, a.id})
    end

    test "lines are logged for the configured channels, with sender and recipient", %{a: a, b: b} do
      whisper(a, b.name, "secret plan")
      Chat.join(a.id, 18, "Logged", "", 1)
      settle()
      [channel] = Chat.channels()
      Chat.send_text(record(a), 18, channel.id, "channel talk", [])
      Moderation.flush()

      assert [%{text: "secret plan", sender_name: sender, recipient_name: recipient, channel_type: 6}] =
               ChatModeration.search(text: "secret")

      assert sender == a.name
      assert recipient == b.name

      assert [%{channel_type: 18, channel_name: "Logged", recipient_name: nil}] =
               ChatModeration.search(text: "channel talk")
    end

    test "logging can be turned off", %{a: a, b: b} do
      Application.put_env(:bezgelor_world, :chat_log_retention_days, 0)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :chat_log_retention_days) end)
      whisper(a, b.name, "unlogged")
      Moderation.flush()
      assert ChatModeration.search(text: "unlogged") == []
    end

    test "only the configured channel types are logged", %{a: a, b: b} do
      Application.put_env(:bezgelor_world, :chat_log_channels, [4])
      on_exit(fn -> Application.delete_env(:bezgelor_world, :chat_log_channels) end)
      whisper(a, b.name, "not in the list")
      Moderation.flush()
      assert ChatModeration.search(text: "not in the list") == []
    end

    test "a GM whisper arrives as from a GM and is logged", %{b: b} do
      assert :ok = Moderation.gm_whisper("Alpha", b.id, "please stop", 42)

      assert expect(:b, :server_chat) ==
               encode(%ServerChat{channel_type: 6, gm: true, from_name: "GM Alpha", text: "please stop"})

      Moderation.flush()
      assert [%{gm: true, sender_name: "GM Alpha", sender_account_id: 42}] = ChatModeration.search(text: "please stop")

      assert {:error, :not_online} = Moderation.gm_whisper("Alpha", 99_999_999, "x")
    end
  end
end
