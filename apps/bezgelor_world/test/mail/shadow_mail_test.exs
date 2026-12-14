defmodule BezgelorWorld.ShadowMailTest do
  @moduledoc """
  Mail sent by a shadow-muted character: the sender sees it sent and pays for it, the recipient
  never gets it, and it is held where an administrator can read it, release it or return it.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures

  alias BezgelorDb.Repo
  alias BezgelorDb.Mail, as: Db
  alias BezgelorProtocol.Packets.World.{ServerCombatReward, ServerMailResult}
  alias BezgelorWorld.Mail
  alias BezgelorWorld.Mail.Admin
  alias BezgelorWorld.Social.Moderation

  @moduletag :database
  @single 175

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    sender = player("Sender")
    receiver = player("Receiver")
    {:ok, sender: sender, receiver: receiver}
  end

  defp shadow(p, mode \\ "shadow") do
    {:ok, mute} =
      Moderation.mute(%{
        character_id: p.character.id,
        account_id: p.account.id,
        mode: mode,
        reason: "spam"
      })

    mute
  end

  defp send_req(to, extra \\ %{}) do
    Map.merge(
      %{
        name: to.character.name,
        realm: "",
        subject: "Hi",
        message: "Buy gold",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 99,
        item_guids: []
      },
      extra
    )
  end

  test "the sender sees the same result and pays the postage, the recipient gets nothing", %{
    sender: s,
    receiver: r
  } do
    shadow(s)

    assert [%ServerCombatReward{new_value: 99_950}, %ServerMailResult{action: 1, result: :ok}] =
             Mail.send_mail(ctx(s), send_req(r))

    assert credits(s) == 99_950
    assert Db.list_inbox(r.character.id) == []
    assert Db.count(r.character.id) == 0
  end

  test "the mail is held for an administrator, with items and credits kept", %{
    sender: s,
    receiver: r
  } do
    shadow(s)
    sword = give(s, @single, 1)

    Mail.send_mail(ctx(s), send_req(r, %{credits: 500, item_guids: [sword.id]}))

    assert [held] = Db.list_held()
    assert held.recipient_id == r.character.id
    assert held.sender_id == s.character.id
    assert held.subject == "Hi"
    assert held.currency_amount == 500
    assert [%{item_id: @single}] = held.attachments
    assert is_integer(held.held_mute_id)
    assert bag_items(s) == []
    assert [%{id: id}] = Db.list_held(character_id: s.character.id)
    assert id == held.id
  end

  test "releasing a held mail delivers it", %{sender: s, receiver: r} do
    shadow(s)
    Mail.send_mail(ctx(s), send_req(r))
    [held] = Db.list_held()

    assert {:ok, _} = Admin.release_held(held.id, nil)

    assert [%{id: id, held_mute_id: nil}] = Db.list_inbox(r.character.id)
    assert id == held.id
    assert Db.list_held() == []
  end

  test "returning a held mail gives it back to the sender", %{sender: s, receiver: r} do
    shadow(s)
    sword = give(s, @single, 1)
    Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id]}))
    [held] = Db.list_held()

    assert {:ok, _} = Admin.return_held(held.id, nil)

    assert Db.list_held() == []
    assert Db.list_inbox(r.character.id) == []
    assert [%{attachments: [_]}] = Db.list_inbox(s.character.id)
  end

  test "a normal mute does not hold mail", %{sender: s, receiver: r} do
    shadow(s, "normal")
    Mail.send_mail(ctx(s), send_req(r))
    assert [%{subject: "Hi"}] = Db.list_inbox(r.character.id)
    assert Db.list_held() == []
  end

  test "mail to a character that does not exist still fails for a shadow-muted sender", %{
    sender: s
  } do
    shadow(s)

    assert [%ServerMailResult{result: result}] =
             Mail.send_mail(ctx(s), send_req(%{character: %{name: "Nobodyhere"}}))

    assert result != :ok
  end
end
