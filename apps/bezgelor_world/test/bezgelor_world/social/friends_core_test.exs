defmodule BezgelorWorld.Social.Friends.CoreTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Social.Friends.Core

  defp ctx(attrs \\ []) do
    Map.merge(
      %{
        inviter: %{id: 1, faction: 167},
        invitee: %{id: 2, faction: 167},
        existing: nil,
        counts: %{friend: 0, rival: 0, ignore: 0},
        invitee_invites: 0,
        pending?: false,
        invitee_ignores_inviter?: false,
        invitee_friends_inviter?: false,
        invitee_settings: %{block_friend_requests: false, ignore_strangers: false},
        note: nil
      },
      Map.new(attrs)
    )
  end

  describe "validate_add/2" do
    test "a plain request is fine for every type" do
      for type <- [0, 1, 3], do: assert(Core.validate_add(ctx(), type) == :ok)
    end

    test "not yourself" do
      assert {:error, :cannot_invite_self} =
               Core.validate_add(ctx(invitee: %{id: 1, faction: 167}), 0)
    end

    test "friends and rivals only within the faction; an ignore works across factions (whispers cross)" do
      assert {:error, :request_denied} = Core.validate_add(ctx(invitee: %{id: 2, faction: 166}), 0)
      assert {:error, :request_denied} = Core.validate_add(ctx(invitee: %{id: 2, faction: 166}), 3)
      assert :ok = Core.validate_add(ctx(invitee: %{id: 2, faction: 166}), 1)
    end

    test "someone you ignore can't be invited or made a rival, but ignoring again says so" do
      assert {:error, :player_on_ignored} = Core.validate_add(ctx(existing: 1), 0)
      assert {:error, :player_on_ignored} = Core.validate_add(ctx(existing: 1), 3)
      assert {:error, :player_already_ignored} = Core.validate_add(ctx(existing: 1), 1)
    end

    test "already friends, already rivals" do
      assert {:error, :player_already_friend} = Core.validate_add(ctx(existing: 0), 0)
      assert {:error, :player_already_rival} = Core.validate_add(ctx(existing: 3), 3)
      assert {:error, :player_already_friend} = Core.validate_add(ctx(existing: 4), 0)
      assert {:error, :player_already_rival} = Core.validate_add(ctx(existing: 4), 3)
    end

    test "a friend can still be made a rival, a rival a friend, either an ignore" do
      assert :ok = Core.validate_add(ctx(existing: 0), 3)
      assert :ok = Core.validate_add(ctx(existing: 3), 0)
      assert :ok = Core.validate_add(ctx(existing: 0), 1)
      assert :ok = Core.validate_add(ctx(existing: 4), 1)
    end

    test "list limits (100 each)" do
      full = %{friend: 100, rival: 100, ignore: 100}
      assert {:error, :max_friends} = Core.validate_add(ctx(counts: full), 0)
      assert {:error, :max_rivals} = Core.validate_add(ctx(counts: full), 3)
      assert {:error, :max_ignored} = Core.validate_add(ctx(counts: full), 1)
      assert :ok = Core.validate_add(ctx(counts: %{friend: 99, rival: 0, ignore: 0}), 0)
    end

    test "too many invites waiting for the invitee, or one already pending" do
      assert {:error, :player_queued_requests} = Core.validate_add(ctx(invitee_invites: 10), 0)
      assert {:error, :player_queued_requests} = Core.validate_add(ctx(pending?: true), 0)
      # ignores and rivals send no invite
      assert :ok = Core.validate_add(ctx(invitee_invites: 10), 3)
    end

    test "note length" do
      assert :ok = Core.validate_add(ctx(note: String.duplicate("a", 255)), 0)
      assert {:error, :invalid_invite_note} = Core.validate_add(ctx(note: String.duplicate("a", 256)), 0)
    end

    test "an invitee who ignores the inviter denies the request" do
      assert {:error, :request_denied} = Core.validate_add(ctx(invitee_ignores_inviter?: true), 0)
    end

    test "an invitee who blocks requests, or ignores strangers" do
      assert {:error, :friends_blocked} =
               Core.validate_add(ctx(invitee_settings: %{block_friend_requests: true}), 0)

      strangers = ctx(invitee_settings: %{ignore_strangers: true})
      assert {:error, :blocked_for_strangers} = Core.validate_add(strangers, 0)
      # friends of the invitee aren't strangers
      assert :ok = Core.validate_add(%{strangers | invitee_friends_inviter?: true}, 0)
      # the setting only concerns invites
      assert :ok = Core.validate_add(strangers, 1)
    end
  end

  describe "list entry changes" do
    test "add_type" do
      assert {:insert, 0} = Core.add_type(nil, 0)
      assert {:insert, 3} = Core.add_type(nil, 3)
      assert :unchanged = Core.add_type(1, 1)
      assert {:update, 1} = Core.add_type(0, 1)
      assert {:update, 1} = Core.add_type(4, 1)
      assert {:update, 4} = Core.add_type(0, 3)
      assert {:update, 4} = Core.add_type(3, 0)
      assert :unchanged = Core.add_type(4, 0)
      assert {:update, 0} = Core.add_type(1, 0)
    end

    test "remove_type: a combined entry loses only the removed half" do
      assert {:update, 3} = Core.remove_type(4, 0)
      assert {:update, 0} = Core.remove_type(4, 3)
      assert :delete = Core.remove_type(0, 0)
      assert :delete = Core.remove_type(1, 1)
      assert :delete = Core.remove_type(3, 3)
    end

    test "friend?" do
      assert Core.friend?(0) and Core.friend?(4)
      refute Core.friend?(1) or Core.friend?(3)
    end
  end

  describe "results and times" do
    test "result codes are NexusForever's FriendshipResult values" do
      assert Core.result_code(:player_not_found) == 0
      assert Core.result_code(:request_denied) == 2
      assert Core.result_code(:request_sent) == 17
      assert Core.result_code(:player_on_ignored) == 21
      assert Core.result_code(:friends_blocked) == 26
      # 27 is unused
      assert Core.result_code(:locations_busy) == 28
      assert Core.result_code(:cannot_invite_self) == 29
      assert Core.result_code(:blocked_for_strangers) == 36
      assert Core.result_code(:privileges_suspended) == 40
      assert Enum.all?(Core.results(), &is_integer(Core.result_code(&1)))
      assert Core.results() |> Enum.map(&Core.result_code/1) |> Enum.uniq() |> length() == length(Core.results())
    end

    test "responses" do
      assert [:mutual, :accept, :decline, :ignore, :invalid] == Enum.map(0..4, &Core.response/1)
    end

    test "days offline is positive and never zero" do
      now = ~U[2026-10-11 12:00:00Z]
      assert Core.days_offline(~U[2026-10-10 12:00:00Z], now) == 1.0
      assert_in_delta Core.days_offline(~U[2026-10-11 06:00:00Z], now), 0.25, 1.0e-9
      assert Core.days_offline(now, now) > 0
      assert Core.days_offline(nil, now) > 0
    end

    test "days left of an invite never goes negative" do
      now = ~U[2026-10-11 12:00:00Z]
      assert Core.days_left(~U[2026-10-18 12:00:00Z], now) == 7.0
      assert Core.days_left(~U[2026-10-01 12:00:00Z], now) == 0.0
    end
  end
end
