defmodule BezgelorProtocol.Packets.World.ServerPathMissionUpdate do
  @moduledoc """
  ServerPathMissionUpdate (0x06BB): new progress for a mission the client
  already knows (NexusForever `ServerPathMissionUpdate`; the same fields are
  the elements of `ServerPathEpisodeProgress`).

  The client (handler `0x14056f150`) finds the mission in its episode and
  ignores the message when it isn't there (send `ServerPathMissionActivate`
  first). When `completed` goes from false to true it completes the mission
  (`PlayerPathMissionComplete`, completion sound, and `PlayerPathRewardAvailable`
  when that finished the episode); otherwise it fires `PlayerPathMissionUpdate`.

  Layout (client unpack `0x14008d580`):

  ```
  path_mission_id            : 15 bits
  completed                  : 1 bit
  objective_completion_flags : 32 bits
  state_flags                : 32 bits
  ```

  What the client makes of the two numbers (PathMission `GetNumCompleted`
  `0x14056d0d0` / `GetMissionState` `0x14056b410`):

    * `objective_completion_flags` is a count for Scan (percent), Assassinate,
      SWAT, Datacube, Infrastructure and the like, a checklist bitmask (the
      count is its popcount) for Area, Vista, Scout, ScavengerHunt,
      ActivateChecklist, FieldStudy, SpecimenSurvey, Mayor, Sheriff, and for
      Demolition/Rescue whose PathSoldierActivate entry has a mode.
    * `state_flags` bit 0 is "started" for Scan/ScanChecklist (without it the
      mission reads as NoMission) and for Assassinate/Demolition/Rescue/SWAT
      (Unlocked vs Started), bit 30 for ScavengerHunt (Unlocked vs Started; it fires
      PlayerPathExplorerScavengerHuntStarted); other types are always Started until complete.
  """

  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct path_mission_id: 0, completed: false, objective_completion_flags: 0, state_flags: 0

  @type t :: %__MODULE__{
          path_mission_id: non_neg_integer(),
          completed: boolean(),
          objective_completion_flags: non_neg_integer(),
          state_flags: non_neg_integer()
        }

  @impl true
  def opcode, do: :server_path_mission_update

  @impl true
  def write(%__MODULE__{} = packet, writer), do: {:ok, write_progress(writer, packet)}

  @doc "The four progress fields, as written here and in ServerPathEpisodeProgress."
  @spec write_progress(PacketWriter.t(), map()) :: PacketWriter.t()
  def write_progress(writer, mission) do
    writer
    |> PacketWriter.write_bits(mission.path_mission_id, 15)
    |> PacketWriter.write_bits(if(mission.completed, do: 1, else: 0), 1)
    |> PacketWriter.write_bits(mission.objective_completion_flags, 32)
    |> PacketWriter.write_bits(mission.state_flags, 32)
  end
end
