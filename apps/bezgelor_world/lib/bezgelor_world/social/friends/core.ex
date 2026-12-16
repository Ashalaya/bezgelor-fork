defmodule BezgelorWorld.Social.Friends.Core do
  @moduledoc """
  The rules of the friends list, as pure functions (the process around them is
  `BezgelorWorld.Social.Friends`). They are NexusForever's
  (`FriendInviteValidator`, `FriendRequestHandler`, the invite response and
  remove handlers), plus the ignore rules NexusForever doesn't have.

  ## Friendship types

  `0` friend, `1` ignore, `3` rival, `4` friend and rival (one entry that is
  both), `8` account friend (a different table).

  ## Results

  A refusal is one of the atoms of `result_code/1`, which map to the
  FriendshipResult values the client words itself (FriendsList addon).
  """

  alias BezgelorWorld.Social.Config

  @results %{
    player_not_found: 0,
    realm_not_found: 1,
    request_denied: 2,
    player_already_friend: 3,
    player_offline: 4,
    friendship_not_found: 5,
    invalid_type: 6,
    request_not_found: 7,
    request_timed_out: 8,
    busy: 9,
    invalid_note: 10,
    max_friends: 11,
    max_rivals: 12,
    max_ignored: 13,
    unable_to_process: 14,
    player_not_friend: 15,
    player_queued_requests: 16,
    request_sent: 17,
    player_already_rival: 18,
    player_already_neighbor: 19,
    player_already_ignored: 20,
    player_on_ignored: 21,
    player_not_rival: 22,
    player_not_ignored: 23,
    player_not_neighbor: 24,
    player_not_of_this_realm: 25,
    friends_blocked: 26,
    locations_busy: 28,
    cannot_invite_self: 29,
    throttled_request: 30,
    contains_profanity: 31,
    invalid_public_note: 32,
    invalid_display_name: 33,
    invalid_email: 34,
    invalid_invite_note: 35,
    blocked_for_strangers: 36,
    invalid_auto_response: 37,
    trial_account_denied: 38,
    name_unavailable: 39,
    privileges_suspended: 40
  }

  @doc """
  The FriendshipResult value of a refusal. NexusForever's enum counts from
  PlayerNotFound = 0 and skips 27; the values here are the ones the FriendsList
  addon's table expects.
  """
  @spec result_code(atom()) :: non_neg_integer()
  def result_code(result), do: Map.fetch!(@results, result)

  @doc "Every result atom."
  def results, do: Map.keys(@results)

  @doc """
  Can `inviter` add `invitee` as `type` (0 friend, 1 ignore, 3 rival)?

  `ctx` carries the facts the process looked up:

    * `:inviter`, `:invitee` - `%{id, faction}` (what the validator needs)
    * `:existing` - the inviter's entry type for the invitee, or nil
    * `:counts` - `%{friend: n, rival: n, ignore: n}` the inviter has
    * `:invitee_invites` - invites already waiting for the invitee
    * `:pending?` - the inviter already has an invite pending for the invitee
    * `:invitee_ignores_inviter?`, `:invitee_friends_inviter?`
    * `:invitee_settings` - `%{block_friend_requests, ignore_strangers}`
    * `:note`

  Returns `:ok` or `{:error, result}`.
  """
  @spec validate_add(map(), 0 | 1 | 3) :: :ok | {:error, atom()}
  def validate_add(ctx, type) do
    %{inviter: inviter, invitee: invitee, existing: existing, counts: counts} = ctx

    cond do
      inviter.id == invitee.id ->
        {:error, :cannot_invite_self}

      # Friends and rivals stay within a faction; an ignore doesn't, because whispers cross factions
      # and a player must be able to silence whoever whispers them.
      inviter.faction != invitee.faction and type != 1 ->
        {:error, :request_denied}

      existing == 1 and type != 1 ->
        {:error, :player_on_ignored}

      already?(existing, type) ->
        {:error, already_result(type)}

      over_limit?(counts, type) ->
        {:error, limit_result(type)}

      type == 0 and (ctx[:pending?] || false) ->
        {:error, :player_queued_requests}

      type == 0 and (ctx[:invitee_invites] || 0) >= Config.get(:max_friend_requests) ->
        {:error, :player_queued_requests}

      not valid_note?(ctx[:note]) ->
        {:error, :invalid_invite_note}

      type == 0 ->
        validate_invitee_wishes(ctx)

      true ->
        :ok
    end
  end

  # Designed: NexusForever's validator has TODOs for these ("PlayerOffline - do we
  # care? FriendsBlocked"). A player who ignores the inviter, blocks requests or
  # ignores strangers gets no invite. The inviter is told "request denied" for
  # an ignore (it doesn't reveal the ignore list as such), and the specific
  # client strings for the other two.
  defp validate_invitee_wishes(ctx) do
    settings = ctx[:invitee_settings] || %{}

    cond do
      ctx[:invitee_ignores_inviter?] -> {:error, :request_denied}
      settings[:block_friend_requests] -> {:error, :friends_blocked}
      settings[:ignore_strangers] and not ctx[:invitee_friends_inviter?] -> {:error, :blocked_for_strangers}
      true -> :ok
    end
  end

  defp already?(existing, type) when existing == type, do: true
  defp already?(4, type) when type in [0, 3], do: true
  defp already?(_, _), do: false

  defp already_result(0), do: :player_already_friend
  defp already_result(1), do: :player_already_ignored
  defp already_result(3), do: :player_already_rival

  defp over_limit?(counts, 0), do: counts.friend >= Config.get(:max_friends)
  defp over_limit?(counts, 1), do: counts.ignore >= Config.get(:max_ignored)
  defp over_limit?(counts, 3), do: counts.rival >= Config.get(:max_rivals)

  defp limit_result(0), do: :max_friends
  defp limit_result(1), do: :max_ignored
  defp limit_result(3), do: :max_rivals

  @doc "Is this note acceptable (absent, or at most `max_note_length` characters)?"
  @spec valid_note?(String.t() | nil) :: boolean()
  def valid_note?(nil), do: true
  def valid_note?(note), do: String.length(note) <= Config.get(:max_note_length)

  @doc """
  What adding `type` does to an existing entry of `existing` (nil: none):
  `{:insert, type}`, `{:update, new_type}` or `:unchanged`. Ignoring replaces
  whatever was there; a rival added to a friend makes the entry both; a friend
  added to a rival makes it both.
  """
  @spec add_type(nil | 0 | 1 | 3 | 4, 0 | 1 | 3) :: {:insert, 0 | 1 | 3} | {:update, 0 | 1 | 3 | 4} | :unchanged
  def add_type(nil, type), do: {:insert, type}
  def add_type(type, type), do: :unchanged
  def add_type(_, 1), do: {:update, 1}
  def add_type(0, 3), do: {:update, 4}
  def add_type(3, 0), do: {:update, 4}
  def add_type(4, _), do: :unchanged
  def add_type(1, type), do: {:update, type}

  @doc """
  What removing `type` from an entry of `existing` does (NexusForever
  `FriendshipRemoveIdentityHandler`): a combined entry loses only that half;
  anything else is deleted.
  """
  @spec remove_type(0 | 1 | 3 | 4, integer()) :: :delete | {:update, 0 | 3}
  def remove_type(4, 0), do: {:update, 3}
  def remove_type(4, 3), do: {:update, 0}
  def remove_type(_, _), do: :delete

  @doc "Is the entry a friend (shows in the friends tab, gets presence)?"
  def friend?(type), do: type in [0, 4]

  @doc "The invite response (ClientFriendshipInviteResponse) as an atom."
  @spec response(integer()) :: :mutual | :accept | :decline | :ignore | :invalid
  def response(0), do: :mutual
  def response(1), do: :accept
  def response(2), do: :decline
  def response(3), do: :ignore
  def response(_), do: :invalid

  @doc "Days a character has been offline, for the client; never exactly 0 (that means online)."
  @spec days_offline(DateTime.t() | nil, DateTime.t()) :: float()
  def days_offline(nil, _now), do: 1.0
  def days_offline(last_online, now), do: max(DateTime.diff(now, last_online, :second) / 86_400, 1.0 / 86_400)

  @doc "Days left of an invite (never negative)."
  @spec days_left(DateTime.t(), DateTime.t()) :: float()
  def days_left(expires_at, now), do: max(DateTime.diff(expires_at, now, :second) / 86_400, 0.0)

  @doc """
  The 3-bit `Seen` of an invite, and back: NexusForever writes 1 for seen; the
  other bits are unknown.
  """
  def seen_flag(true), do: 1
  def seen_flag(_), do: 0
end
