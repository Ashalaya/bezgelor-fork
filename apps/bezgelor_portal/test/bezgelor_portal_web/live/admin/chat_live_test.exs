defmodule BezgelorPortalWeb.Admin.ChatLiveTest do
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.{Authorization, Characters, ChatModeration, Realms}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Chat, Moderation, Presence}

  @all ["chat.view_logs", "chat.mute", "chat.whisper", "events.broadcast_message"]

  defp character(prefix) do
    n = System.unique_integer([:positive])
    {:ok, account} = BezgelorDb.Accounts.create_account("chat#{n}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "Test", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix = n |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {:ok, c} =
      Characters.create_character(account.id, %{
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 7,
        realm_id: realm.id,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 100
      })

    c
  end

  # Put a character online with the test process as its connection.
  defp online(c) do
    Presence.online(%{
      character_id: c.id,
      account_id: c.account_id,
      name: c.name,
      faction: c.faction_id,
      race: c.race,
      class: c.class,
      sex: c.sex,
      path: 0,
      level: c.level,
      world_id: 1,
      instance_id: 1,
      world_zone_id: 100,
      guid: 1,
      connection: self()
    })

    Presence.sync()
    flush_packets()
  end

  # Take the character offline while the test's database connection still exists.
  defp offline(c) do
    Presence.offline(c.id)
    Presence.sync()
    BezgelorWorld.Social.Friends.sync()
    BezgelorWorld.Social.Chat.sync()
  end

  defp flush_packets do
    receive do
      {:"$gen_cast", {:send_packet, _, _}} -> flush_packets()
    after
      100 -> :ok
    end
  end

  defp log_line(attrs) do
    ChatModeration.insert_logs([
      Map.merge(
        %{channel_type: 6, sender_name: "Sender", recipient_name: "Recipient", text: "hello", gm: false},
        attrs
      )
    ])
  end

  @tag permissions: @all
  test "the console states what it keeps and for how long", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/chat")
    assert html =~ "Chat Moderation"
    assert html =~ "whispers included"
    assert html =~ "<strong>7</strong>"
  end

  describe "the log" do
    @tag permissions: @all
    test "a search finds lines and is audited with its filters", %{conn: conn, admin: admin} do
      log_line(%{text: "buy my gold at example.test", sender_name: "Spammer"})
      log_line(%{text: "nothing to see", sender_name: "Innocent"})

      {:ok, view, _html} = live(conn, ~p"/admin/chat")

      html =
        view
        |> form("#log-search", %{"text" => "gold", "sender" => "", "recipient" => "", "channel" => "6", "hours" => "24"})
        |> render_submit()

      assert html =~ "buy my gold"
      refute html =~ "nothing to see"
      assert html =~ "1 matching line"

      assert [%{action: "chat.search", details: details}] = Authorization.list_audit_log(admin_id: admin.id)
      assert details["filters"]["text"] == "gold"
      assert details["filters"]["channel"] == "6"
    end

    @tag permissions: ["chat.mute"]
    test "without chat.view_logs there is no log tab and a forged search is refused", %{conn: conn, admin: admin} do
      log_line(%{text: "private"})
      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      refute has_element?(view, "button[phx-value-tab=log]")
      refute has_element?(view, "#log-search")

      html = render_hook(view, "search", %{"text" => "private"})
      refute html =~ "private</td>"
      assert Authorization.list_audit_log(admin_id: admin.id) == []
    end

    @tag permissions: ["chat.delete_logs" | @all]
    test "a player's logged lines can be erased, audited", %{conn: conn, admin: admin} do
      target = character("Erased")
      log_line(%{sender_character_id: target.id, text: "to be erased"})
      log_line(%{sender_character_id: -1, text: "kept"})

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = view |> form("#delete-logs", %{"name" => target.name}) |> render_submit()
      assert html =~ "Deleted 1 logged line"
      assert [%{text: "kept"}] = ChatModeration.search()

      assert [%{action: "chat.delete_logs", target_id: id}] = Authorization.list_audit_log(admin_id: admin.id)
      assert id == target.id
    end
  end

  describe "mutes" do
    @tag permissions: @all
    test "mute a character: stored, enforced, told to the player, audited", %{conn: conn, admin: admin} do
      target = character("Loud")
      online(target)

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      view |> element("button", "Mutes") |> render_click()

      html =
        view
        |> form("#mute-form", %{"name" => target.name, "minutes" => "30", "reason" => "spam", "account_wide" => "true"})
        |> render_submit()

      assert html =~ "#{target.name} is muted"
      assert html =~ target.name
      assert {:muted, %{reason: "spam"}} = Moderation.check(target.id, target.account_id)

      # the player is told on the System channel
      assert_receive {:"$gen_cast", {:send_packet, :server_chat, payload}}
      assert payload =~ "silenced" or byte_size(payload) > 10

      assert [%{reason: "spam", account_wide: true, muted_by_account_id: by}] = ChatModeration.active_mutes()
      assert by == admin.id

      assert [%{action: "chat.mute", target_id: id, details: details}] =
               Authorization.list_audit_log(admin_id: admin.id)

      assert id == target.id and details["minutes"] == 30
      offline(target)
    end

    @tag permissions: @all
    test "lift a mute", %{conn: conn, admin: admin} do
      target = character("Quiet")
      {:ok, mute} = Moderation.mute(%{character_id: target.id, account_id: target.account_id, minutes: 60})

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = view |> element("button", "Mutes") |> render_click()
      assert html =~ target.name

      html = view |> element("button[phx-click=lift][phx-value-id='#{mute.id}']") |> render_click()
      assert html =~ "Mute lifted"
      assert Moderation.check(target.id, target.account_id) == :ok

      actions = Authorization.list_audit_log(admin_id: admin.id) |> Enum.map(& &1.action)
      assert "chat.unmute" in actions
    end

    @tag permissions: @all
    test "an unknown character is refused", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      view |> element("button", "Mutes") |> render_click()
      html = view |> form("#mute-form", %{"name" => "Nobodyatallxyz", "minutes" => "5"}) |> render_submit()
      assert html =~ "No such character"
    end

    @tag permissions: @all
    test "a shadow mute is stored with its mode, shown as shadow and never told to the player", %{conn: conn, admin: admin} do
      target = character("Hidden")
      online(target)

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      view |> element("button", "Mutes") |> render_click()

      html =
        view
        |> form("#mute-form", %{"name" => target.name, "minutes" => "30", "reason" => "gold spam", "mode" => "shadow"})
        |> render_submit()

      assert html =~ "#{target.name} is muted"
      assert html =~ "badge-shadow"
      assert {:shadow, %{reason: "gold spam"}} = Moderation.check(target.id, target.account_id)
      assert [%{mode: "shadow"}] = ChatModeration.active_mutes()
      refute_receive {:"$gen_cast", {:send_packet, _, _}}, 300

      assert [%{details: %{"mode" => "shadow"}}] = Authorization.list_audit_log(admin_id: admin.id)
      offline(target)
    end

    @tag permissions: @all
    test "a normal mute is not marked as shadow", %{conn: conn} do
      target = character("Plain")
      {:ok, _} = Moderation.mute(%{character_id: target.id, account_id: target.account_id, minutes: 60})
      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = view |> element("button", "Mutes") |> render_click()
      assert html =~ target.name
      refute html =~ "badge-shadow"
    end

    @tag permissions: @all
    test "held mail is listed and can be released or returned", %{conn: conn, admin: admin} do
      sender = character("Gold")
      recipient = character("Target")
      {:ok, mute} = Moderation.mute(%{character_id: sender.id, account_id: sender.account_id, mode: "shadow"})
      now = DateTime.utc_now()

      held = fn subject ->
        {:ok, mail} =
          BezgelorDb.Mail.insert_mail(%{
            recipient_id: recipient.id,
            sender_id: sender.id,
            sender_name: sender.name,
            subject: subject,
            create_time: now,
            deliver_at: now,
            held_mute_id: mute.id
          })

        mail
      end

      one = held.("Cheap gold here")
      two = held.("More gold")

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = view |> element("button", "Mutes") |> render_click()
      assert html =~ "Held mail"
      assert html =~ "Cheap gold here"

      html = view |> element("button[phx-click=release_held][phx-value-id='#{one.id}']") |> render_click()
      assert html =~ "Mail released"
      assert [%{id: id}] = BezgelorDb.Mail.list_inbox(recipient.id)
      assert id == one.id

      html = view |> element("button[phx-click=return_held][phx-value-id='#{two.id}']") |> render_click()
      assert html =~ "Mail returned"
      assert [%{id: back}] = BezgelorDb.Mail.list_inbox(sender.id)
      assert back == two.id
      assert BezgelorDb.Mail.list_held() == []

      actions = Authorization.list_audit_log(admin_id: admin.id) |> Enum.map(& &1.action)
      assert "chat.release_held_mail" in actions and "chat.return_held_mail" in actions
    end

    @tag permissions: ["chat.view_logs"]
    test "shadowed log lines are marked", %{conn: conn} do
      log_line(%{text: "swallowed line", shadowed: true})
      {:ok, view, _html} = live(conn, ~p"/admin/chat")

      html =
        view
        |> form("#log-search", %{"text" => "swallowed", "sender" => "", "recipient" => "", "channel" => "", "hours" => ""})
        |> render_submit()

      assert html =~ "swallowed line"
      assert html =~ "badge-shadow"
    end

    @tag permissions: ["chat.view_logs"]
    test "without chat.mute a forged mute is refused", %{conn: conn} do
      target = character("Safe")
      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = render_hook(view, "mute", %{"name" => target.name, "minutes" => "5"})
      assert html =~ "the chat.mute permission"
      assert Moderation.check(target.id, target.account_id) == :ok
    end
  end

  describe "GM whisper" do
    @tag permissions: @all
    test "reaches the player from 'GM <name>', is logged and audited", %{conn: conn, admin: admin} do
      target = character("Whispered")
      online(target)

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      view |> element("button", "GM whisper") |> render_click()

      html =
        view
        |> form("#whisper-form", %{"name" => target.name, "label" => "Moderator", "text" => "please be nice"})
        |> render_submit()

      assert html =~ "Whispered to #{target.name}"

      assert_receive {:"$gen_cast", {:send_packet, :server_chat, payload}}

      assert payload ==
               Social.encode(%ServerChat{channel_type: 6, gm: true, from_name: "GM Moderator", text: "please be nice"})

      Moderation.flush()
      assert [%{gm: true, sender_name: "GM Moderator"}] = ChatModeration.search(text: "please be nice")

      assert [%{action: "chat.gm_whisper", details: details}] = Authorization.list_audit_log(admin_id: admin.id)
      assert details["as"] == "GM Moderator" and details["text"] == "please be nice"
      offline(target)
    end

    @tag permissions: @all
    test "an offline character can't be whispered", %{conn: conn} do
      target = character("Away")
      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      view |> element("button", "GM whisper") |> render_click()
      html = view |> form("#whisper-form", %{"name" => target.name, "label" => "Team", "text" => "hi"}) |> render_submit()
      assert html =~ "not online"
    end
  end

  describe "channels and announcements" do
    @tag permissions: @all
    test "custom channels are listed and can be closed", %{conn: conn, admin: admin} do
      owner = character("Owner")
      online(owner)
      Chat.join(owner.id, 18, "AdminSees", "", 1)
      Chat.sync()
      flush_packets()

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      html = view |> element("button", "Channels") |> render_click()
      assert html =~ "AdminSees"
      assert html =~ owner.name

      [channel] = Chat.channels() |> Enum.filter(&(&1.name == "AdminSees"))
      html = view |> element("button[phx-click=close_channel][phx-value-id='#{channel.id}']") |> render_click()
      assert html =~ "Channel closed"
      Chat.sync()
      assert Chat.channels() |> Enum.filter(&(&1.name == "AdminSees")) == []

      assert "chat.close_channel" in (Authorization.list_audit_log(admin_id: admin.id) |> Enum.map(& &1.action))
      offline(owner)
    end

    @tag permissions: @all
    test "an announcement reaches the realm, is kept in the log and audited", %{conn: conn, admin: admin} do
      :ok = BezgelorWorld.WorldManager.register_session(admin.id, 1, "Listener", self())
      on_exit(fn -> BezgelorWorld.WorldManager.unregister_session(admin.id) end)

      {:ok, view, _html} = live(conn, ~p"/admin/chat")
      view |> element("button", "Announce") |> render_click()

      html = view |> form("#announce-form", %{"message" => "Maintenance at noon", "tier" => "high"}) |> render_submit()
      assert html =~ "Announcement sent to"
      assert_receive {:send_packet, :server_realm_broadcast, _payload}

      assert [%{text: "Maintenance at noon", channel_type: 2}] = ChatModeration.search(text: "Maintenance")
      assert "chat.announce" in (Authorization.list_audit_log(admin_id: admin.id) |> Enum.map(& &1.action))
    end
  end

end
