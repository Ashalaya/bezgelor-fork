defmodule BezgelorProtocol.Packets.World.ServerSpellMissed do
  @moduledoc """
  Server message 0x07FB (NexusForever's table names the id `ServerSpellRemove`; the opcode atom
  keeps that name): some of a cast's targets were missed.

  `server_unique_id` uint32 (the cast's id, as in ServerSpellStart and ServerSpellGo), a uint32
  count, then per target: `unit_id` uint32, `reason` 4 bits, `time_ms` uint32 (WildStar64
  unpack 0x1400956e0).

  The client's handler (HandleGameMessage case 0x07FB, 0x1403ee1fe) looks the cast up by its id
  and drops the message for an unknown one. For a known cast, 0x14053f090 marks the cast (its
  state at +0x150 becomes 6) and, for each target whose reason is 0, calls 0x140542a30 with the
  target, 0x10 or 0x11 (whether the player is that target) and the entry's time; an entry with
  another reason only formats a text (0x302f) that it frees again. Read from the disassembly.

  What 0x140542a30 shows was not read here. The Genesis Prime server's notes (Jim Daily) trace it
  to the UI event AttackMissed with miss type 0 (`GameLib.CodeEnumMissType.Dodge`) when the player
  is the caster or the target, which the stock FloatText add-on shows over the target as
  "Deflect"; a damage description with combat result Avoid raises no such floater. That last
  step is theirs, not checked in our client (provenance: reference, unconfirmed).

  `time_ms` goes to 0x140542a30 as an argument; by the same notes it is added to the time of the
  miss's visual, so 0 adds nothing. The server sends reason 0 and time 0 only.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type miss :: %{unit_id: non_neg_integer(), reason: 0..15, time_ms: non_neg_integer()}
  @type t :: %__MODULE__{server_unique_id: non_neg_integer(), misses: [miss()]}

  defstruct server_unique_id: 0, misses: []

  @doc "Miss reason 0, `CodeEnumMissType.Dodge`: the client shows it as Deflect."
  def reason_dodge, do: 0

  @impl true
  def opcode, do: :server_spell_remove

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint32(p.server_unique_id)
      |> PacketWriter.write_uint32(length(p.misses))

    {:ok,
     Enum.reduce(p.misses, writer, fn m, w ->
       w
       |> PacketWriter.write_uint32(m.unit_id)
       |> PacketWriter.write_bits(Map.get(m, :reason, 0), 4)
       |> PacketWriter.write_uint32(Map.get(m, :time_ms, 0))
     end)}
  end
end
