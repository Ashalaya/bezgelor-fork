defmodule BezgelorProtocol.Packets.World.Friendship.Macros do
  @moduledoc false

  # A message module: `packet Name, :opcode, fields do body end`, where the body
  # sees the struct as `p` and the writer as `w` and returns the writer.
  defmacro packet(name, opcode, fields, do: body) do
    quote do
      defmodule unquote(name) do
        @moduledoc false
        @behaviour BezgelorProtocol.Packet.Writable
        alias BezgelorProtocol.Packets.World.Friendship
        alias BezgelorProtocol.PacketWriter
        defstruct unquote(fields)

        @impl true
        def opcode, do: unquote(opcode)

        @impl true
        def write(var!(p), var!(w)), do: {:ok, unquote(body)}
      end
    end
  end
end

defmodule BezgelorProtocol.Packets.World.Friendship do
  @moduledoc """
  The server's friendship messages (friends, rivals, ignores, invites,
  presence and account friends). Layouts are the client's own
  (`docs/community/protocol/families/friendship.md`; every one is checked by
  the client oracle in `test/client_oracle/social_packets_test.exs`), which
  differ from NexusForever's in a few widths: the zone-changed count is 16 bits
  (NexusForever 32), the account private note's account id is 64 bits
  (NexusForever 32).

  Shared shapes, as maps:

    * identity `{realm_id, character_id}` (14 bits + uint64)
    * friend: `%{id, identity, note, type}` (FriendData)
    * invite: `%{id, identity, seen, expiry_days, note, name, class, path, level}`
    * account character: `%{name, identity, class, race, path, level,
      world_zone_id, faction}` (CharacterData)

  Friendship types: 0 friend, 1 ignore, 3 rival, 4 friend and rival, 8 account.
  Presence: 0 available, 1 away, 2 busy, 3 invisible.
  """

  alias BezgelorProtocol.PacketWriter

  @doc false
  def identity(writer, {realm_id, id}) do
    writer |> PacketWriter.write_bits(realm_id, 14) |> PacketWriter.write_uint64(id)
  end

  # Build 16042 sets bTemporary for IDs below 2^48 (0x1405dac0d).
  # Use the same offset for every reference to a stored character friendship.
  # Character identities, account friendships and invites have separate keys.
  @doc false
  def write_friendship_id(writer, id), do: PacketWriter.write_uint64(writer, 0x0001_0000_0000_0000 + id)

  @doc false
  def friend_data(writer, f) do
    writer
    |> write_friendship_id(f.id)
    |> identity(f.identity)
    |> PacketWriter.write_wide_string(Map.get(f, :note) || "")
    |> PacketWriter.write_bits(f.type, 4)
  end

  @doc false
  def account_character(writer, c) do
    writer
    |> PacketWriter.write_character_name(c.name)
    |> identity(c.identity)
    |> PacketWriter.write_bits(c.class, 14)
    |> PacketWriter.write_bits(c.race, 14)
    |> PacketWriter.write_bits(c.path, 32)
    |> PacketWriter.write_bits(c.level, 32)
    |> PacketWriter.write_bits(c.world_zone_id, 15)
    |> PacketWriter.write_bits(c.faction, 14)
  end

  import BezgelorProtocol.Packets.World.Friendship.Macros, only: [packet: 4]

  ## Characters

  # 0x03BE: the player's friends, rivals and ignores (those it added).
  packet List, :server_friendship_list, friends: [] do
    w = PacketWriter.write_bits(w, length(p.friends), 16)
    Enum.reduce(p.friends, w, &Friendship.friend_data(&2, &1))
  end

  # 0x03B5
  packet Add, :server_friendship_add, friend: nil do
    Friendship.friend_data(w, p.friend)
  end

  # 0x03C3
  packet Remove, :server_friendship_remove, id: 0 do
    Friendship.write_friendship_id(w, p.id)
  end

  # 0x03C9
  packet SetNote, :server_friendship_set_note, id: 0, note: "" do
    w |> Friendship.write_friendship_id(p.id) |> PacketWriter.write_wide_string(p.note || "")
  end

  # 0x03CB
  packet TypeUpdate, :server_friendship_type_update, id: 0, type: 0 do
    w |> Friendship.write_friendship_id(p.id) |> PacketWriter.write_bits(p.type, 4)
  end

  # 0x03C4: a refusal or confirmation. The message is empty; the client
  # words `result` itself (FriendshipResult).
  packet Result, :server_friendship_result, message: "", result: 0 do
    w |> PacketWriter.write_wide_string(p.message) |> PacketWriter.write_bits(p.result, 6)
  end

  # 0x03BA: invites received.
  packet InviteList, :server_friendship_invite_list, invites: [] do
    w = PacketWriter.write_bits(w, length(p.invites), 16)

    Enum.reduce(p.invites, w, fn i, w ->
      w
      |> PacketWriter.write_uint64(i.id)
      |> Friendship.identity(i.identity)
      |> PacketWriter.write_bits(i.seen, 3)
      |> PacketWriter.write_float32(i.expiry_days * 1.0)
      |> PacketWriter.write_wide_string(i.note || "")
      |> PacketWriter.write_character_name(i.name)
      |> PacketWriter.write_bits(i.class, 14)
      |> PacketWriter.write_bits(i.path, 3)
      |> PacketWriter.write_bits(i.level, 8)
    end)
  end

  # 0x03BB
  packet InviteRemove, :server_friendship_invite_remove, id: 0 do
    PacketWriter.write_uint64(w, p.id)
  end

  # 0x03C6
  packet LevelUpdate, :server_friendship_level_update, identity: {1, 0}, level: 1 do
    w |> Friendship.identity(p.identity) |> PacketWriter.write_bits(p.level, 32)
  end

  # 0x03CA: days since the character was last online; 0 means online now (the
  # FriendsList addon tests `fLastOnline == 0`).
  packet LastOnlineUpdate, :server_friendship_last_online_update, identity: {1, 0}, days: 0.0 do
    w |> Friendship.identity(p.identity) |> PacketWriter.write_last_online_days(p.days)
  end

  # 0x03C0: `locations` is [{friendship_id, world_zone_id}].
  packet LocationUpdate, :server_friendship_location_update, locations: [] do
    w = PacketWriter.write_bits(w, length(p.locations), 8)
    w = Enum.reduce(p.locations, w, fn {id, _}, w -> Friendship.write_friendship_id(w, id) end)
    Enum.reduce(p.locations, w, fn {_, zone}, w -> PacketWriter.write_uint32(w, zone) end)
  end

  # 0x03A5
  packet IgnoreStrangersState, :server_friendship_ignore_strangers_state, flags: 0 do
    PacketWriter.write_uint32(w, p.flags)
  end

  ## Account friends

  # 0x03A3
  packet AccountList, :server_friendship_account_list, friends: [] do
    w = PacketWriter.write_uint32(w, length(p.friends))

    Enum.reduce(p.friends, w, fn f, w ->
      w =
        w
        |> PacketWriter.write_uint32(f.account_id)
        |> PacketWriter.write_uint64(f.id)
        |> PacketWriter.write_wide_string(f.public_note || "")
        |> PacketWriter.write_last_online_days(f.days_since_login)
        |> PacketWriter.write_wide_string(f.private_note || "")
        |> PacketWriter.write_wide_string(f.display_name || "")
        |> PacketWriter.write_bits(f.presence, 3)
        |> PacketWriter.write_uint32(length(f.characters))

      Enum.reduce(f.characters, w, &Friendship.account_character(&2, &1))
    end)
  end

  # 0x0399: an account friend's characters online now, and its presence.
  packet AccountUpdate, :server_friendship_account_update, account_id: 0, presence: 0, characters: [] do
    w =
      w
      |> PacketWriter.write_uint32(p.account_id)
      |> PacketWriter.write_bits(p.presence, 3)
      |> PacketWriter.write_uint32(length(p.characters))

    Enum.reduce(p.characters, w, &Friendship.account_character(&2, &1))
  end

  # 0x039A
  packet AccountRemovedCharacter, :server_friendship_account_removed_character,
    account_id: 0,
    identity: {1, 0} do
    w |> PacketWriter.write_uint32(p.account_id) |> Friendship.identity(p.identity)
  end

  # 0x039C
  packet AccountDisplayNameUpdate, :server_friendship_account_display_name_update,
    account_id: 0,
    display_name: "" do
    w |> PacketWriter.write_uint32(p.account_id) |> PacketWriter.write_wide_string(p.display_name)
  end

  # 0x039F
  packet AccountInviteList, :server_friendship_account_invite_list, account_id: 0, invites: [] do
    w =
      w
      |> PacketWriter.write_uint32(p.account_id)
      |> PacketWriter.write_uint32(length(p.invites))

    Enum.reduce(p.invites, w, fn i, w ->
      w
      |> PacketWriter.write_uint64(i.id)
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_wide_string(i.display_name)
      |> PacketWriter.write_wide_string(i.note || "")
      |> PacketWriter.write_float32(i.expiry_days * 1.0)
      |> PacketWriter.write_uint32(i.seen)
    end)
  end

  # 0x03A0
  packet AccountInviteRemove, :server_friendship_account_invite_remove, account_id: 0, id: 0 do
    w |> PacketWriter.write_uint32(p.account_id) |> PacketWriter.write_uint64(p.id)
  end

  # 0x03A6: the player's own account status.
  packet AccountPersonalStatus, :server_friendship_account_personal_status,
    public_note: "",
    nickname: "",
    presence: 0,
    block_stranger_requests: false do
    w
    |> PacketWriter.write_wide_string(p.public_note)
    |> PacketWriter.write_wide_string(p.nickname)
    |> PacketWriter.write_bits(p.presence, 3)
    |> PacketWriter.write_bits(if(p.block_stranger_requests, do: 1, else: 0), 1)
  end

  # 0x03AA
  packet AccountPresenceUpdate, :server_friendship_account_presence_update,
    account_id: 0,
    presence: 0 do
    w |> PacketWriter.write_uint32(p.account_id) |> PacketWriter.write_bits(p.presence, 3)
  end

  # 0x03AD
  packet AccountPublicNote, :server_friendship_account_public_note, account_id: 0, note: "" do
    w |> PacketWriter.write_uint32(p.account_id) |> PacketWriter.write_wide_string(p.note || "")
  end

  # 0x03AE: the account id is 64 bits (the account friend id), not 32.
  packet AccountPrivateNote, :server_friendship_account_private_note, id: 0, note: "" do
    w |> PacketWriter.write_uint64(p.id) |> PacketWriter.write_wide_string(p.note || "")
  end

  # 0x03B0
  packet AccountRemoved, :server_friendship_account_removed, id: 0 do
    PacketWriter.write_uint64(w, p.id)
  end

  # 0x03B1
  packet AccountLastOnlineUpdate, :server_friendship_account_last_online_update,
    account_id: 0,
    days: 0.0 do
    w |> PacketWriter.write_uint32(p.account_id) |> PacketWriter.write_last_online_days(p.days)
  end

  # 0x03B2
  packet AccountCharacterLevelUpdate, :server_friendship_account_character_level_update,
    account_id: 0,
    identity: {1, 0},
    level: 1 do
    w
    |> PacketWriter.write_uint32(p.account_id)
    |> Friendship.identity(p.identity)
    |> PacketWriter.write_bits(p.level, 8)
  end

  # 0x03A4: `zones` is [{account_friend_id, identity, world_zone_id}].
  packet AccountCharacterZoneChanged, :server_friendship_account_character_zone_changed,
    zones: [] do
    w = PacketWriter.write_bits(w, length(p.zones), 16)

    Enum.reduce(p.zones, w, fn {id, identity, zone}, w ->
      w
      |> PacketWriter.write_uint64(id)
      |> Friendship.identity(identity)
      |> PacketWriter.write_bits(zone, 15)
    end)
  end
end
