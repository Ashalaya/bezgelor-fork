defmodule BezgelorWorld.Social.Chat.Core do
  @moduledoc """
  The rules of custom chat channels, as pure functions over a state map (the
  process around them is `BezgelorWorld.Social.Chat`). They are NexusForever's
  `ChatChannel` (join, leave, kick, owner, moderator, mute, password, list),
  with the permission checks as it has them.

  A channel: `%{id, type, name, password, owner, members: %{character_id =>
  %{flags, position}}}`, flags 1 owner, 2 moderator, 4 muted. Member names are
  kept in `state.names` for the lists and actions. Functions return
  `{:ok, state, effects}` or `{:error, result}`; effects are
  `{:send, character_id, packet}` for the process to deliver and
  `{:db, operation}` for it to persist:

    * `{:db, {:add_member, channel_id, character_id, flags, position}}`
    * `{:db, {:remove_member, channel_id, character_id}}`
    * `{:db, {:set_flags, channel_id, character_id, flags}}`
    * `{:db, {:update_channel, channel_id, %{password: ..., owner_character_id: ...}}}`
    * `{:db, {:delete_channel, channel_id}}`

  ## Results

  A ChatResult value the client words itself (ChatLog addon), see `result_code/1`.
  """

  import Bitwise, only: [|||: 2]

  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P

  @custom 18

  @owner 1
  @moderator 2
  @muted 4

  @results %{
    ok: 0,
    doesnt_exist: 1,
    bad_password: 2,
    no_permissions: 3,
    no_speaking: 4,
    muted: 5,
    throttled: 6,
    not_in_group: 8,
    not_in_guild: 9,
    not_in_society: 10,
    not_guild_officer: 11,
    already_member: 12,
    bad_name: 13,
    not_member: 14,
    not_in_war_party: 15,
    not_war_party_officer: 16,
    invalid_message_text: 17,
    invalid_password_text: 18,
    truncated_text: 19,
    invalid_character_name: 20,
    gm_muted: 21,
    too_many_custom_channels: 23,
    missing_entitlement: 24
  }

  # ChatChannelAction
  @actions %{
    pass_owner: 1,
    add_moderator: 2,
    remove_moderator: 3,
    muted: 4,
    unmuted: 5,
    kicked: 6,
    add_password: 8,
    remove_password: 9
  }

  @doc "ChatResult value of a result atom."
  @spec result_code(atom()) :: non_neg_integer()
  def result_code(result), do: Map.fetch!(@results, result)

  @doc "Member flag: owner."
  def owner_flag, do: @owner
  @doc "Member flag: moderator."
  def moderator_flag, do: @moderator
  @doc "Member flag: muted."
  def muted_flag, do: @muted

  @doc "An empty state."
  def new, do: %{channels: %{}, by_name: %{}, names: %{}, joined: %{}}

  @doc """
  A state with channels loaded from the database: channel maps as in the
  moduledoc, and the names of their members.
  """
  def load(channels, names) do
    Enum.reduce(channels, %{new() | names: names}, &put_channel(&2, &1))
  end

  @doc "The channel with this chat id."
  def channel(state, chat_id), do: state.channels[chat_id]

  @doc "The channel of this type and name (case-insensitive)."
  def find(state, type, name) do
    case state.by_name[{type, String.downcase(name)}] do
      nil -> nil
      id -> state.channels[id]
    end
  end

  @doc "How many custom channels a character is in."
  def joined_count(state, cid), do: length(Map.get(state.joined, cid, []))

  @doc "The chat ids of the channels a character is in."
  def channels_of(state, cid), do: Map.get(state.joined, cid, [])

  @doc "A new, empty channel (the process has stored it and knows its id)."
  def add_channel(state, %{id: _, type: _, name: _} = channel) do
    channel = Map.merge(%{password: nil, owner: nil, members: %{}}, channel)
    put_channel(state, channel)
  end

  defp put_channel(state, channel) do
    joined =
      Enum.reduce(Map.keys(channel.members), state.joined, fn cid, acc ->
        Map.update(acc, cid, [channel.id], &Enum.uniq([channel.id | &1]))
      end)

    %{
      state
      | channels: Map.put(state.channels, channel.id, channel),
        by_name: Map.put(state.by_name, {channel.type, String.downcase(channel.name)}, channel.id),
        joined: joined
    }
  end

  @doc """
  A player joins the custom channel `name` (ClientChatJoin). `player` is
  `%{id, name}`; `max` the channels one player may be in. Returns
  `{:ok, state, effects}`, `{:error, result}`, or `:create` when the channel
  doesn't exist yet and the caller has to store a new one first (checks that
  can be made before are made here: the name and password must be valid).
  """
  def join(state, player, type, name, password, order, max) do
    cond do
      type != @custom ->
        {:error, :throttled}

      joined_count(state, player.id) >= max ->
        {:error, :too_many_custom_channels}

      true ->
        case find(state, type, name) do
          nil ->
            cond do
              not valid_name?(name) -> {:error, :bad_name}
              password not in [nil, ""] and not valid_password?(password) -> {:error, :bad_password}
              true -> :create
            end

          channel ->
            join_channel(state, channel, player, password, order)
        end
    end
  end

  @doc "Join an existing channel with a password (also used for a channel just created)."
  def join_channel(state, channel, player, password, order) do
    cond do
      Map.has_key?(channel.members, player.id) ->
        {:error, :already_member}

      channel.password not in [nil, ""] and channel.password != password ->
        {:error, :bad_password}

      true ->
        # The first member of an ownerless channel owns it.
        ownerless? = channel.owner == nil
        {flags, owner} = if ownerless?, do: {@owner, player.id}, else: {0, channel.owner}

        channel = %{
          channel
          | owner: owner,
            members: Map.put(channel.members, player.id, %{flags: flags, position: order})
        }

        state = put_channel(%{state | names: Map.put(state.names, player.id, player.name)}, channel)

        effects =
          [{:db, {:add_member, channel.id, player.id, flags, order}}] ++
            if(ownerless?,
              do: [{:db, {:update_channel, channel.id, %{owner_character_id: owner}}}],
              else: []
            ) ++ [{:send, player.id, join_packet(channel, player.id)}]

        {:ok, state, effects}
    end
  end

  @doc "The ServerChatJoin for one member of a channel."
  def join_packet(channel, cid) do
    member = channel.members[cid] || %{flags: 0, position: 0}

    %P.Join{
      channel_id: channel.type,
      chat_id: channel.id,
      name: channel.name,
      member_count: map_size(channel.members),
      flags: member.flags,
      order: member.position
    }
  end

  @doc """
  A player leaves (ClientChatLeave), or is removed (`reason`: 0 left, 1 kicked).
  The owner leaving passes ownership to a moderator, else any member; the last
  member leaving deletes the channel.
  """
  def leave(state, cid, chat_id, reason \\ 0) do
    with {:ok, channel} <- member_channel(state, chat_id, cid) do
      members = Map.delete(channel.members, cid)

      effects =
        [
          {:db, {:remove_member, chat_id, cid}},
          {:send, cid, %P.Leave{channel_id: channel.type, chat_id: chat_id, reason: reason}}
        ]

      state = %{state | joined: Map.update(state.joined, cid, [], &List.delete(&1, chat_id))}

      cond do
        map_size(members) == 0 ->
          state = drop_channel(state, channel)
          {:ok, state, effects ++ [{:db, {:delete_channel, chat_id}}]}

        channel.owner == cid ->
          successor = successor(members)
          members = Map.update!(members, successor, &%{&1 | flags: Bitwise.bor(&1.flags, @owner)})
          channel = %{channel | owner: successor, members: members}
          actor = name(state, cid)

          effects =
            effects ++
              [
                {:db, {:set_flags, chat_id, successor, members[successor].flags}},
                {:db, {:update_channel, chat_id, %{owner_character_id: successor}}}
              ] ++
              action_effects(state, channel, actor, name(state, successor), :pass_owner)

          {:ok, put_channel(state, channel), effects}

        true ->
          {:ok, put_channel(state, %{channel | members: members}), effects}
      end
    end
  end

  defp successor(members) do
    members
    |> Enum.sort_by(fn {cid, m} -> {Bitwise.band(m.flags, @moderator) == 0, cid} end)
    |> hd()
    |> elem(0)
  end

  defp drop_channel(state, channel) do
    %{
      state
      | channels: Map.delete(state.channels, channel.id),
        by_name: Map.delete(state.by_name, {channel.type, String.downcase(channel.name)})
    }
  end

  @doc "Remove a member without telling it (the character is gone)."
  def forget(state, cid) do
    Enum.reduce(channels_of(state, cid), {state, []}, fn chat_id, {st, fx} ->
      case leave(st, cid, chat_id, 0) do
        {:ok, st, effects} -> {st, fx ++ Enum.reject(effects, &match?({:send, ^cid, _}, &1))}
        _ -> {st, fx}
      end
    end)
  end

  @doc "ClientChatKick: an owner or moderator removes another member."
  def kick(state, source, chat_id, target_name) do
    with {:ok, channel} <- member_channel(state, chat_id, source),
         :ok <- require_flag(channel, source, @owner ||| @moderator),
         {:ok, target} <- find_member(state, channel, target_name),
         :ok <- not_self(source, target) do
      actor = name(state, source)
      announce = action_effects(state, channel, actor, name(state, target), :kicked)

      case leave(state, target, chat_id, 1) do
        {:ok, state, effects} -> {:ok, state, announce ++ effects}
      end
    end
  end

  @doc "ClientChatOwner: the owner passes ownership to another member."
  def pass_owner(state, source, chat_id, target_name) do
    with {:ok, channel} <- member_channel(state, chat_id, source),
         :ok <- require_flag(channel, source, @owner),
         {:ok, target} <- find_member(state, channel, target_name),
         :ok <- not_self(source, target) do
      members =
        channel.members
        |> Map.update!(source, &%{&1 | flags: Bitwise.band(&1.flags, Bitwise.bnot(@owner))})
        |> Map.update!(target, &%{&1 | flags: Bitwise.bor(&1.flags, @owner)})

      channel = %{channel | owner: target, members: members}

      effects =
        [
          {:db, {:set_flags, chat_id, source, members[source].flags}},
          {:db, {:set_flags, chat_id, target, members[target].flags}},
          {:db, {:update_channel, chat_id, %{owner_character_id: target}}}
        ] ++
          action_effects(state, channel, name(state, source), name(state, target), :pass_owner) ++
          flag_effects(channel, [source, target])

      {:ok, put_channel(state, channel), effects}
    end
  end

  @doc "ClientChatModerator: the owner makes a member a moderator, or not."
  def set_moderator(state, source, chat_id, target_name, set?) do
    with {:ok, channel} <- member_channel(state, chat_id, source),
         :ok <- require_flag(channel, source, @owner),
         {:ok, target} <- find_member(state, channel, target_name),
         :ok <- not_self(source, target) do
      set_member_flag(state, channel, source, target, @moderator, set?, if(set?, do: :add_moderator, else: :remove_moderator))
    end
  end

  @doc "ClientChatMute: an owner or moderator (un)mutes a member."
  def set_muted(state, source, chat_id, target_name, set?) do
    with {:ok, channel} <- member_channel(state, chat_id, source),
         :ok <- require_flag(channel, source, @owner ||| @moderator),
         {:ok, target} <- find_member(state, channel, target_name),
         :ok <- not_self(source, target) do
      set_member_flag(state, channel, source, target, @muted, set?, if(set?, do: :muted, else: :unmuted))
    end
  end

  defp set_member_flag(state, channel, source, target, flag, set?, action) do
    update = fn flags ->
      if set?, do: Bitwise.bor(flags, flag), else: Bitwise.band(flags, Bitwise.bnot(flag))
    end

    members = Map.update!(channel.members, target, &%{&1 | flags: update.(&1.flags)})
    channel = %{channel | members: members}

    effects =
      [{:db, {:set_flags, channel.id, target, members[target].flags}}] ++
        action_effects(state, channel, name(state, source), name(state, target), action) ++
        flag_effects(channel, [target])

    {:ok, put_channel(state, channel), effects}
  end

  @doc "ClientChatPassword: the owner sets or removes the password (empty removes)."
  def set_password(state, source, chat_id, password) do
    with {:ok, channel} <- member_channel(state, chat_id, source),
         :ok <- require_flag(channel, source, @owner),
         :ok <- password_ok(password) do
      password = if password == "", do: nil, else: password
      channel = %{channel | password: password}
      action = if password, do: :add_password, else: :remove_password

      effects =
        [{:db, {:update_channel, chat_id, %{password: password}}}] ++
          action_effects(state, channel, name(state, source), "", action)

      {:ok, put_channel(state, channel), effects}
    end
  end

  @doc "ClientChatList: the members of a channel, to a member."
  def list(state, cid, chat_id) do
    with {:ok, channel} <- member_channel(state, chat_id, cid) do
      members =
        channel.members
        |> Enum.map(fn {id, m} -> {name(state, id), m.flags} end)
        |> Enum.sort()

      {:ok, state,
       [{:send, cid, %P.MemberList{channel_id: channel.type, chat_id: chat_id, members: members}}]}
    end
  end

  @doc """
  May `cid` speak in the channel? `{:ok, channel}` or the result the client
  shows (NexusForever `SendTextAsync`: not a member, muted).
  """
  def can_speak(state, cid, chat_id) do
    with {:ok, channel} <- member_channel(state, chat_id, cid) do
      if Bitwise.band(channel.members[cid].flags, @muted) != 0,
        do: {:error, :no_speaking},
        else: {:ok, channel}
    end
  end

  ## Helpers

  defp member_channel(state, chat_id, cid) do
    case state.channels[chat_id] do
      nil -> {:error, :doesnt_exist}
      %{type: @custom} = channel -> if Map.has_key?(channel.members, cid), do: {:ok, channel}, else: {:error, :not_member}
      _ -> {:error, :doesnt_exist}
    end
  end

  defp require_flag(channel, cid, mask) do
    if Bitwise.band(channel.members[cid].flags, mask) != 0, do: :ok, else: {:error, :no_permissions}
  end

  defp find_member(state, channel, target_name) do
    lower = target_name |> String.trim() |> BezgelorDb.BotNames.bare() |> String.downcase()

    case Enum.find(Map.keys(channel.members), fn id ->
           String.downcase(name(state, id) || "") == lower
         end) do
      nil -> {:error, :not_member}
      id -> {:ok, id}
    end
  end

  defp not_self(source, source), do: {:error, :invalid_character_name}
  defp not_self(_source, _target), do: :ok

  defp password_ok(password) do
    if password == "" or valid_password?(password), do: :ok, else: {:error, :invalid_password_text}
  end

  defp name(state, cid), do: Map.get(state.names, cid, "")

  # Everyone in the channel is told what happened (ServerChatAction).
  defp action_effects(_state, channel, actor, acted_on, action) do
    packet = %P.Action{
      channel_id: channel.type,
      chat_id: channel.id,
      actor: actor,
      acted_on: acted_on,
      action: Map.fetch!(@actions, action)
    }

    for cid <- Map.keys(channel.members), do: {:send, cid, packet}
  end

  # The member whose flags changed is told its new flags (ServerChatFlag).
  defp flag_effects(channel, cids) do
    for cid <- cids, Map.has_key?(channel.members, cid) do
      {:send, cid,
       %P.Flag{channel_id: channel.type, chat_id: channel.id, flags: channel.members[cid].flags}}
    end
  end

  # Channel names: 3-32 letters, digits, spaces and a few separators (designed;
  # NexusForever defers to its text filter, which has no rules here).
  @doc "Is this an acceptable channel name?"
  def valid_name?(name) when is_binary(name) do
    String.length(name) in 1..32 and Regex.match?(~r/^[\p{L}\p{N}][\p{L}\p{N} _.'-]*$/u, name)
  end

  def valid_name?(_), do: false

  @doc "Is this an acceptable channel password?"
  def valid_password?(password) when is_binary(password),
    do: String.length(password) in 1..32 and not String.contains?(password, ["\n", "\r"])

  def valid_password?(_), do: false

end
