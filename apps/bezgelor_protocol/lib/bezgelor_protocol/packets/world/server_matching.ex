defmodule BezgelorProtocol.Packets.World.ServerMatchingQueueJoin do
  @moduledoc """
  ServerMatchingQueueJoin (0x05DF): the player is in a matching queue
  (`MatchingJoinQueue` event; the MatchMaker addon builds its queue window).

  Client unpack (docs/community/protocol/messages.json): the queue's map data
  (MatchType 5, MatchingGameMapIds count u32 + u32 each, MatchingGameType 14,
  QueueFlags 32), the queue data (MatchType 5, IsParty 1, QueueTime u32 ms,
  AverageWaitTime u32 ms), QueuedRoles 32. Same widths as NexusForever.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct match_type: 0,
            map_ids: [],
            matching_game_type: 0,
            queue_flags: 0,
            is_party: false,
            queue_time_ms: 0,
            average_wait_ms: 0,
            queued_roles: 0

  @impl true
  def opcode, do: :server_matching_queue_join

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(p.match_type, 5)
      |> PacketWriter.write_bits(length(p.map_ids), 32)

    writer =
      Enum.reduce(p.map_ids, writer, fn id, w -> PacketWriter.write_bits(w, id, 32) end)

    {:ok,
     writer
     |> PacketWriter.write_bits(p.matching_game_type, 14)
     |> PacketWriter.write_bits(p.queue_flags, 32)
     |> PacketWriter.write_bits(p.match_type, 5)
     |> PacketWriter.write_bits(if(p.is_party, do: 1, else: 0), 1)
     |> PacketWriter.write_bits(p.queue_time_ms, 32)
     |> PacketWriter.write_bits(p.average_wait_ms, 32)
     |> PacketWriter.write_bits(p.queued_roles, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingQueueResultAnnounce do
  @moduledoc """
  ServerMatchingQueueResultAnnounce (0x05E1): the result of a queue request or
  why the player left a queue (`MatchQueueResult`, 6 bits) and the resulting
  queue status (`MatchingQueueStatus`, 4 bits). 10 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct result: 0, status: 0

  @impl true
  def opcode, do: :server_matching_queue_result_announce

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.result, 6)
     |> PacketWriter.write_bits(p.status, 4)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingQueueStatus do
  @moduledoc """
  ServerMatchingQueueStatus (0x05E3): the player's matching state. Status 4,
  JoinedMatchType 5 (the match type of the matching game the player is in; 16
  = none), ReadyMatchType 5 (the type a role check or pending match is for;
  16 = none), then **16 single bits**, bit `i` set when the player is queued
  for match type `i` (NexusForever writes these as a byte buffer; on the wire
  they are 16 one-bit fields). 14 + 16 = 30 bits.

  `queues_joined` is the list of queued match type integers.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct status: 0, joined_match_type: 16, ready_match_type: 16, queues_joined: []

  @impl true
  def opcode, do: :server_matching_queue_status

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(p.status, 4)
      |> PacketWriter.write_bits(p.joined_match_type, 5)
      |> PacketWriter.write_bits(p.ready_match_type, 5)

    writer =
      Enum.reduce(0..15, writer, fn i, w ->
        PacketWriter.write_bits(w, if(i in p.queues_joined, do: 1, else: 0), 1)
      end)

    {:ok, PacketWriter.flush_bits(writer)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingRoleCheckStarted do
  @moduledoc """
  ServerMatchingRoleCheckStarted (0x05F1): open the role confirmation popup
  (`MatchingRoleCheckStarted(bRolesRequired)`). With `roles_required` false it
  only asks to accept or decline. 1 bit.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct roles_required: true

  @impl true
  def opcode, do: :server_matching_role_check_started

  @impl true
  def write(%__MODULE__{roles_required: r}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(if(r, do: 1, else: 0), 1) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingGroupMemberRoleSelection do
  @moduledoc """
  ServerMatchingGroupMemberRoleSelection (0x0600): a group member's role
  choice in a group role check. Identity (RealmId 14, Id 64) and Role 32
  (bit flags: Tank 1, Healer 2, DPS 4). 110 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct realm_id: nil, character_id: 0, role: 0

  @impl true
  def opcode, do: :server_matching_group_member_role_selection

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.realm_id || BezgelorCore.Realm.id(), 14)
     |> PacketWriter.write_uint64_bits(p.character_id)
     |> PacketWriter.write_bits(p.role, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchReady do
  @moduledoc """
  ServerMatchingMatchReady (0x05CA): a match was found; show the accept popup
  (`MatchingGameReady`). MatchType 5, PendingAllies u32, PendingEnemies u32.
  69 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct match_type: 0, pending_allies: 0, pending_enemies: 0

  @impl true
  def opcode, do: :server_matching_match_ready

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.match_type, 5)
     |> PacketWriter.write_bits(p.pending_allies, 32)
     |> PacketWriter.write_bits(p.pending_enemies, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchInProgressReady do
  @moduledoc """
  ServerMatchingMatchInProgressReady (0x05C4): a match already in progress has
  a place for the player (replacements). MatchType 5, PendingAllies u32,
  CurrentAllies u32. 69 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct match_type: 0, pending_allies: 0, current_allies: 0

  @impl true
  def opcode, do: :server_matching_match_in_progress_ready

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.match_type, 5)
     |> PacketWriter.write_bits(p.pending_allies, 32)
     |> PacketWriter.write_bits(p.current_allies, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchParticipantCountUpdate do
  @moduledoc """
  ServerMatchingMatchParticipantCountUpdate (0x05CC): one more participant
  accepted; `ally` true for the player's own side, false for the enemy side
  (`MatchingGamePendingUpdate`). 1 bit.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct ally: true

  @impl true
  def opcode, do: :server_matching_match_participant_count_update

  @impl true
  def write(%__MODULE__{ally: a}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(if(a, do: 1, else: 0), 1) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchReadyCancel do
  @moduledoc "ServerMatchingMatchReadyCancel (0x05BC): the pending match was cancelled (declined or expired). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_ready_cancel
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchJoined do
  @moduledoc """
  ServerMatchingMatchJoined (0x05C6): the player is now a member of a matching
  game (`MatchJoined`). MatchingGameMapId is **14 bits** (NexusForever writes 32).
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct matching_game_map_id: 0

  @impl true
  def opcode, do: :server_matching_match_joined

  @impl true
  def write(%__MODULE__{matching_game_map_id: id}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(id, 14) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchEntered do
  @moduledoc "ServerMatchingMatchEntered (0x05BF): the player entered the match's map (`MatchEntered`). MatchingGameMapId u32."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct matching_game_map_id: 0

  @impl true
  def opcode, do: :server_matching_match_entered

  @impl true
  def write(%__MODULE__{matching_game_map_id: id}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(id, 32) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchExited do
  @moduledoc "ServerMatchingMatchExited (0x05C0): the player left the match's map (`MatchExited`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_exited
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchLeft do
  @moduledoc """
  ServerMatchingMatchLeft (0x05DC): the player is no longer a member of the
  matching game (`MatchLeft`). Type 5 bits (the match type).
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct type: 0

  @impl true
  def opcode, do: :server_matching_match_left

  @impl true
  def write(%__MODULE__{type: t}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(t, 5) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchFinished do
  @moduledoc "ServerMatchingMatchFinished (0x05BE): the matching game is over (`MatchFinished`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_finished
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingAverageWaitTimeUpdate do
  @moduledoc "ServerMatchingAverageWaitTimeUpdate (0x0628): Type 5 (match type), AverageWaitTime u32 (ms). 37 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct type: 0, average_wait_time_ms: 0

  @impl true
  def opcode, do: :server_matching_average_wait_time_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.type, 5)
     |> PacketWriter.write_bits(p.average_wait_time_ms, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingPenaltyUpdated do
  @moduledoc """
  ServerMatchingPenaltyUpdated (0x05D9): queue penalty remaining per match
  type (`MatchingPenaltyUpdated`). 64 bytes: 16 u32 values in ms, indexed by
  match type; `penalty_times_ms` is padded with zeros to 16.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct penalty_times_ms: []

  @impl true
  def opcode, do: :server_matching_penalty_updated

  @impl true
  def write(%__MODULE__{penalty_times_ms: times}, writer) do
    values = Enum.take(times ++ List.duplicate(0, 16), 16)
    {:ok, values |> Enum.reduce(writer, &PacketWriter.write_bits(&2, &1, 32)) |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingEligibilityChanged do
  @moduledoc "ServerMatchingEligibilityChanged (0x05B8): MatchingEligibilityFlags u32 (a group member's eligibility for the queued content changed)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct flags: 0

  @impl true
  def opcode, do: :server_matching_eligibility_changed

  @impl true
  def write(%__MODULE__{flags: f}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(f, 32) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingGroupIsQueued do
  @moduledoc "ServerMatchingGroupIsQueued (0x05F2): the group is looking for replacements (`MatchLookingForReplacements`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_group_is_queued
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingLeftQueue do
  @moduledoc "ServerMatchingLeftQueue (0x0604): the group stopped looking for replacements (`MatchStoppedLookingForReplacements`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_left_queue
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingManager0x5B0 do
  @moduledoc "ServerMatchingManager0x5B0 (0x05B0): an unidentified 1-bit flag (NexusForever calls it Unknown)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct unknown: 0

  @impl true
  def opcode, do: :server_matching_manager0x5b0

  @impl true
  def write(%__MODULE__{unknown: u}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(u, 1) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingListPlayersQueuedForMap do
  @moduledoc """
  ServerMatchingListPlayersQueuedForMap (0x060A): the players queued for a
  map. MapId u32, count u32, then per player (layout: structs.md
  QueuedPlayerInfo): Identity (14 + 64), Name (wide string), Faction 14, Race
  14, Class 14, Gender **2** (NexusForever: 14), Level u32, Path 3, Field30
  u32, Field34 1, Field38 u32, Field3C float32, five stat entries (u16 + u8),
  PrimeLevels count u32, then (WorldId 15, Level 16) each.

  A player is a map with `realm_id`, `character_id`, `name`, `faction`,
  `race`, `class`, `gender`, `level`, `path` (all required except the
  optional `stats` (five `{u16, u8}`), `prime_levels` (`[{world_id, level}]`)
  and the unknown `unknown_30`, `unknown_34`, `unknown_38`, `unknown_3c`).
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct map_id: 0, players: []

  @impl true
  def opcode, do: :server_matching_list_players_queued_for_map

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(p.map_id, 32)
      |> PacketWriter.write_bits(length(p.players), 32)

    {:ok, p.players |> Enum.reduce(writer, &player/2) |> PacketWriter.flush_bits()}
  end

  defp player(pl, w) do
    stats = Enum.take(Map.get(pl, :stats, []) ++ List.duplicate({0, 0}, 5), 5)
    primes = Map.get(pl, :prime_levels, [])

    w =
      w
      |> PacketWriter.write_bits(Map.get(pl, :realm_id) || BezgelorCore.Realm.id(), 14)
      |> PacketWriter.write_uint64_bits(pl.character_id)
      |> PacketWriter.write_character_name(pl.name)
      |> PacketWriter.write_bits(pl.faction, 14)
      |> PacketWriter.write_bits(pl.race, 14)
      |> PacketWriter.write_bits(pl.class, 14)
      |> PacketWriter.write_bits(pl.gender, 2)
      |> PacketWriter.write_bits(pl.level, 32)
      |> PacketWriter.write_bits(pl.path, 3)
      |> PacketWriter.write_bits(Map.get(pl, :unknown_30, 0), 32)
      |> PacketWriter.write_bits(Map.get(pl, :unknown_34, 0), 1)
      |> PacketWriter.write_bits(Map.get(pl, :unknown_38, 0), 32)
      |> PacketWriter.write_float32_bits(Map.get(pl, :unknown_3c, 0.0) / 1)

    w =
      Enum.reduce(stats, w, fn {a, b}, w ->
        w |> PacketWriter.write_bits(a, 16) |> PacketWriter.write_bits(b, 8)
      end)

    w = PacketWriter.write_bits(w, length(primes), 32)

    Enum.reduce(primes, w, fn {world, level}, w ->
      w |> PacketWriter.write_bits(world, 15) |> PacketWriter.write_bits(level, 16)
    end)
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchVoteKickBegin do
  @moduledoc """
  ServerMatchingMatchVoteKickBegin (0x0614): a kick vote started
  (`MatchVoteKickBegin`). Initiator and member to kick, each an identity
  (RealmId 14, Id 64). 156 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct initiator_realm_id: nil, initiator_id: 0, target_realm_id: nil, target_id: 0

  @impl true
  def opcode, do: :server_matching_match_vote_kick_begin

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.initiator_realm_id || BezgelorCore.Realm.id(), 14)
     |> PacketWriter.write_uint64_bits(p.initiator_id)
     |> PacketWriter.write_bits(p.target_realm_id || BezgelorCore.Realm.id(), 14)
     |> PacketWriter.write_uint64_bits(p.target_id)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchVoteKickCancelled do
  @moduledoc "ServerMatchingMatchVoteKickCancelled (0x060D): the kick vote was cancelled (`MatchVoteKickEnd`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_vote_kick_cancelled
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchVoteKickFailed do
  @moduledoc "ServerMatchingMatchVoteKickFailed (0x0612): the kick vote failed (`MatchVoteKickEnd`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_vote_kick_failed
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchVoteKickSucceeded do
  @moduledoc "ServerMatchingMatchVoteKickSucceeded (0x061A): the kick vote passed (`MatchVoteKickEnd`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_vote_kick_succeeded
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchKickCooldownUpdate do
  @moduledoc """
  ServerMatchingMatchKickCooldownUpdate (0x0616): the result of a kick vote
  request that was refused, with the wait before the next vote. Result 6
  (`MatchQueueResult`), WaitTimeBeforeVoteMS u32. 38 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct result: 0, wait_time_ms: 0

  @impl true
  def opcode, do: :server_matching_match_kick_cooldown_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.result, 6)
     |> PacketWriter.write_bits(p.wait_time_ms, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchOperationResult do
  @moduledoc """
  ServerMatchingMatchOperationResult (0x0623): the result of a match
  operation request (surrender vote, replacements): Result 6
  (`MatchQueueResult`), WaitTimeBeforeVoteMS u32. 38 bits.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct result: 0, wait_time_ms: 0

  @impl true
  def opcode, do: :server_matching_match_operation_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.result, 6)
     |> PacketWriter.write_bits(p.wait_time_ms, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchVoteSurrenderBegin do
  @moduledoc "ServerMatchingMatchVoteSurrenderBegin (0x0621): a surrender (PvP) or disband (PvE) vote started. No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_vote_surrender_begin
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchVoteSurrenderFailed do
  @moduledoc "ServerMatchingMatchVoteSurrenderFailed (0x061F): the surrender vote ended without passing (`MatchVoteSurrenderEnd`). No payload."
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []
  @impl true
  def opcode, do: :server_matching_match_vote_surrender_failed
  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

# -- PvP (not sent by anything yet; the layouts are the client's) -------------------

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchPvpPoolUpdated do
  @moduledoc """
  ServerMatchingMatchPvpPoolUpdated (0x05E5): the respawns each team has left
  in a DeathmatchPool match (an arena): two u32, Team 1 (Red) then Team 2
  (Blue), 64 bits. The client's unpack copies the 8 bytes into the match state
  it reads as `tLivesRemaining[Team1]` / `[Team2]` (MatchTracker.lua,
  death.lua); NexusForever's model has the same two fields.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct lives_team1: 0, lives_team2: 0

  @impl true
  def opcode, do: :server_matching_match_pvp_pool_updated

  @impl true
  def write(%__MODULE__{lives_team1: a, lives_team2: b}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(a, 32) |> PacketWriter.write_bits(b, 32) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingPvpInactivityAlert do
  @moduledoc "ServerMatchingPvpInactivityAlert (0x05E6): RemainingTimeMs u32 (`MatchingPvpInactivityAlert`)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct remaining_time_ms: 0

  @impl true
  def opcode, do: :server_matching_pvp_inactivity_alert

  @impl true
  def write(%__MODULE__{remaining_time_ms: v}, writer),
    do: {:ok, writer |> PacketWriter.write_bits(v, 32) |> PacketWriter.flush_bits()}
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingPvpKillNotification do
  @moduledoc """
  ServerMatchingPvpKillNotification (0x05E7): KillerType 2, a killer variant,
  VictimType 2, a victim variant, VictimTeam 2, DeathReason 3. A variant is
  `{:player, realm_id, character_id, field2}` (type 0: 14 + 64 + 5 bits),
  `{:creature, field0, field1}` (type 1: 32 + 18) or `{:other, bit}` (type 2: 1).
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct killer: {:other, 0}, victim: {:other, 0}, victim_team: 0, death_reason: 0

  @impl true
  def opcode, do: :server_matching_pvp_kill_notification

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> variant(p.killer)
     |> variant(p.victim)
     |> PacketWriter.write_bits(p.victim_team, 2)
     |> PacketWriter.write_bits(p.death_reason, 3)
     |> PacketWriter.flush_bits()}
  end

  defp variant(w, {:player, realm, id, f2}) do
    w
    |> PacketWriter.write_bits(0, 2)
    |> PacketWriter.write_bits(realm, 14)
    |> PacketWriter.write_uint64_bits(id)
    |> PacketWriter.write_bits(f2, 5)
  end

  defp variant(w, {:creature, f0, f1}) do
    w |> PacketWriter.write_bits(1, 2) |> PacketWriter.write_bits(f0, 32) |> PacketWriter.write_bits(f1, 18)
  end

  defp variant(w, {:other, bit}), do: w |> PacketWriter.write_bits(2, 2) |> PacketWriter.write_bits(bit, 1)
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchPvpStateInitial do
  @moduledoc "ServerMatchingMatchPvpStateInitial (0x05E8): Team 2, StateInfo (State 3, TimeElapsed u32). 37 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct team: 0, state: 0, time_elapsed_ms: 0

  @impl true
  def opcode, do: :server_matching_match_pvp_state_initial

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.team, 2)
     |> PacketWriter.write_bits(p.state, 3)
     |> PacketWriter.write_bits(p.time_elapsed_ms, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchPvpStateUpdated do
  @moduledoc "ServerMatchingMatchPvpStateUpdated (0x05EA): State 3, TimeElapsed u32. 35 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct state: 0, time_elapsed_ms: 0

  @impl true
  def opcode, do: :server_matching_match_pvp_state_updated

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.state, 3)
     |> PacketWriter.write_bits(p.time_elapsed_ms, 32)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingMatchPvpFinished do
  @moduledoc "ServerMatchingMatchPvpFinished (0x05E9): Winner 2, Reason 3, then 8 bytes (`results`, a u64; the client layout, NexusForever's differs). 69 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct winner: 0, reason: 0, results: 0

  @impl true
  def opcode, do: :server_matching_match_pvp_finished

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.winner, 2)
     |> PacketWriter.write_bits(p.reason, 3)
     |> PacketWriter.write_uint64_bits(p.results)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingPvpRatingUpdated do
  @moduledoc "ServerMatchingPvpRatingUpdated (0x05ED): Rating, Wins, Losses, Draws (u32 each), Type 3. 131 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct rating: 0, wins: 0, losses: 0, draws: 0, type: 0

  @impl true
  def opcode, do: :server_matching_pvp_rating_updated

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.rating, 32)
     |> PacketWriter.write_bits(p.wins, 32)
     |> PacketWriter.write_bits(p.losses, 32)
     |> PacketWriter.write_bits(p.draws, 32)
     |> PacketWriter.write_bits(p.type, 3)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMatchingPvpTeamInfoUpdate do
  @moduledoc "ServerMatchingPvpTeamInfoUpdate (0x05EE): two team names (wide strings), then 8 bytes (`info`, a u64; the client layout, NexusForever's differs)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct names: ["", ""], info: 0

  @impl true
  def opcode, do: :server_matching_pvp_team_info_update

  @impl true
  def write(%__MODULE__{names: [a, b], info: info}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_wide_string(a)
     |> PacketWriter.write_wide_string(b)
     |> PacketWriter.write_uint64_bits(info)
     |> PacketWriter.flush_bits()}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerWarPartyMatchResults do
  @moduledoc "ServerWarPartyMatchResults (0x0954): two entries of four u32 each (`entries`: a list of two 4-element lists; the client layout, NexusForever's differs). 256 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct entries: [[0, 0, 0, 0], [0, 0, 0, 0]]

  @impl true
  def opcode, do: :server_war_party_match_results

  @impl true
  def write(%__MODULE__{entries: entries}, writer) do
    writer =
      for entry <- entries, v <- entry, reduce: writer do
        w -> PacketWriter.write_bits(w, v, 32)
      end

    {:ok, PacketWriter.flush_bits(writer)}
  end
end
