defmodule BezgelorWorld.Handler.ToggleWeaponsHandler do
  @moduledoc """
  ClientToggleWeapons (0x0177): the player drew or sheathed their weapons. Layout: one bit, true
  when sheathed (the client writes `value != 0`, WildStar64.exe 0x14007e610, shared with
  ClientSetSprintState). NexusForever's `ClientToggleWeaponsHandler` sets the player's
  Stat Sheathed (15; 0 weapons out, 1 sheathed) from it; the zone sends the stat to the other players
  in it (ServerEntityStatUpdateInteger, as `Zone.CreatureCombat.combat_stance/2` does for a creature).
  The player's own client has already changed its model, so it is not sent the change.

  A player who enters the zone later sees every other player sheathed (the stat their entity is
  created with); the stance is not kept.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger
  alias BezgelorWorld.Zone.Instance

  require Logger

  @impl true
  def handle(payload, state) do
    session = state.session_data

    with {:ok, sheathed?} <- read(payload),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      Instance.broadcast_packet(
        {world_id, session[:instance_id] || 1},
        %ServerEntityStatUpdateInteger{
          unit_id: guid,
          stat: ServerEntityStatUpdateInteger.stat_sheathed(),
          value: if(sheathed?, do: 1, else: 0)
        },
        guid
      )
    else
      {:error, reason} ->
        Logger.warning("Failed to parse ClientToggleWeapons: #{inspect(reason)}")

      _ ->
        :ok
    end

    {:ok, state}
  end

  @doc "Parse ClientToggleWeapons: true when the weapons are sheathed."
  @spec read(binary()) :: {:ok, boolean()} | {:error, term()}
  def read(payload) do
    with {:ok, bit, _reader} <- PacketReader.read_bit(PacketReader.new(payload)),
         do: {:ok, bit == 1}
  end
end
