defmodule BezgelorWorld.Social.ShadowMuteTest do
  @moduledoc """
  A shadow mute: the muted player's chat, whispers, group invites, trade requests and friend and
  ignore requests look as if they worked, and nobody else receives them. The player is never told
  about the mute, when it is set, when it is lifted or when it ends.
  """
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database
  @moduletag :database

  import BezgelorWorld.SocialCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{ChatModeration, Friendships}
  alias BezgelorProtocol.Packets.World.Chat.ServerChatAccept
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Social.{Friends, Moderation, Presence, Whisper}
  alias BezgelorWorld.Trade

  setup do
    start_db()
    a = create_character("Alfa")
    b = create_character("Bravo")
    login(a, :a)
    login(b, :b)
    for tag <- [:a, :b], do: packets(tag)
    {:ok, a: a, b: b}
  end

  defp record(c), do: Presence.get(c.id)

  defp shadow(c, extra \\ %{}) do
    {:ok, mute} =
      Moderation.mute(
        Map.merge(
          %{character_id: c.id, account_id: c.account_id, mode: "shadow", reason: "spam"},
          extra
        )
      )

    mute
  end

  defp whisper(sender, to_name, text) do
    Whisper.send_whisper(record(sender), %{
      to_name: to_name,
      to_realm: "",
      message: text,
      formats: [],
      chat_message_id: 7,
      account_whisper: false
    })
  end

  test "setting and lifting a shadow mute tells the player nothing", %{a: a} do
    mute = shadow(a)
    assert mute.mode == "shadow"
    assert packets(:a) == []

    assert {:ok, _} = Moderation.lift(mute.id, nil)
    assert packets(:a) == []
  end

  test "a shadow mute is reported as such, a normal mute as before", %{a: a, b: b} do
    shadow(a)
    assert {:shadow, %{reason: "spam"}} = Moderation.check(a.id, a.account_id)
    assert Moderation.shadowed?(a.id)

    {:ok, _} = Moderation.mute(%{character_id: b.id, account_id: b.account_id, reason: "x"})
    assert {:muted, _} = Moderation.check(b.id, b.account_id)
    refute Moderation.shadowed?(b.id)
  end

  test "an account-wide shadow mute covers the account's other characters", %{a: a} do
    sibling = create_character("Sibling") |> then(&%{&1 | account_id: a.account_id})
    shadow(a, %{account_wide: true})
    assert Moderation.shadowed?(sibling.id, a.account_id)
  end

  test "a whisper looks sent, reaches nobody and is never throttled, and is logged as shadowed",
       %{a: a, b: b} do
    shadow(a)

    for n <- 1..60 do
      assert [%ServerChatAccept{sender_name: name}] = whisper(a, b.name, "line #{n}")
      assert name == b.name
    end

    assert packets(:b) == []
    Moderation.flush()

    assert [%{shadowed: true, sender_character_id: id, recipient_character_id: rid}] =
             ChatModeration.search(text: "line 1", sender: a.name, limit: 1)

    assert id == a.id and rid == b.id
  end

  test "a whisper to someone who is not there still fails as it would for anyone", %{a: a} do
    shadow(a)
    assert [%P.WhisperFail{}] = whisper(a, "Nobodyhere", "hello")
  end

  test "after the mute is lifted the whisper arrives", %{a: a, b: b} do
    mute = shadow(a)
    whisper(a, b.name, "hidden")
    assert packets(:b) == []
    {:ok, _} = Moderation.lift(mute.id, nil)
    whisper(a, b.name, "heard")
    assert {:server_chat, _} = List.keyfind(packets(:b), :server_chat, 0)
  end

  test "a channel line is logged as shadowed and the throttle gives nothing away", %{a: a} do
    shadow(a)

    for n <- 1..40,
        do: assert(:ok = Moderation.shadow_line(record(a), 18, 5, "channel talk #{n}"))

    Moderation.flush()
    rows = ChatModeration.search(sender: a.name, limit: 100)
    assert rows != []
    assert Enum.all?(rows, &(&1.shadowed and &1.channel_type == 18 and &1.chat_id == 5))
  end

  test "friend, ignore and account friend requests go nowhere", %{a: a, b: b} do
    shadow(a)
    Friends.add_by_name(a.id, b.name, "", 0, "hello")
    Friends.add_by_name(a.id, b.name, "", 1, nil)
    Friends.account(a.id, {:add_by_email, "someone@example.com", nil})
    Friends.sync()

    assert %{invites_received: []} = Friendships.graph(b.id)
    assert %{listed: [], invites_sent: []} = Friendships.graph(a.id)
    refute Friends.ignores?(a.id, b.id)
    assert packets(:b) == []
    assert packets(:a) == []
  end

  test "a group invite and a join request go nowhere", %{a: a, b: b} do
    for {c, n} <- [{a, 1}, {b, 2}], do: online(c, n)
    on_exit(fn -> for c <- [a, b], do: Manager.player_offline(c.id) end)
    shadow(a)

    Manager.request(:invite, [a.id, b.name, System.monotonic_time(:millisecond)])
    Manager.request(:request_join, [a.id, b.name, System.monotonic_time(:millisecond)])
    Manager.sync()

    assert Manager.state().invited == %{}
    assert Manager.group_id(a.id) == nil
    assert Manager.group_id(b.id) == nil
  end

  test "a trade request goes nowhere", %{a: a} do
    shadow(a)

    context = %{
      character_id: a.id,
      guid: EntityId.player(a.id),
      name: a.name,
      connection: self(),
      world_id: 426,
      instance_id: 1
    }

    assert :ok = Trade.initiate(context, EntityId.player(a.id) + 1)
    refute_receive _, 300
    refute Trade.active?(a.id)
  end

  defp online(c, n) do
    Manager.player_online(c.id, %{
      name: c.name,
      faction: 166,
      race: 1,
      class: 1,
      sex: 0,
      level: 5,
      path: 0,
      guid: EntityId.player(c.id),
      connection: connection({:grp, n}),
      world_id: 426,
      world_zone_id: 647,
      instance_id: 1,
      position: {0.0, 0.0, 0.0},
      health: 600,
      health_max: 600
    })
  end
end
