defmodule BezgelorWorld.Handler.ReplayLevelHandler do
  @moduledoc """
  ClientReplayLevelRequest (0x07A5): the player asked to see a level-up effect again. The client's
  `GameLib.ReplayLevelUp(level)` sends it; the Level Up Unlocks window's replay button is its only
  caller in the shipped addons. Layout: the level, uint32. NexusForever's `ClientReplayLevelHandler`
  casts Spell4Base 53378 ("Animation, PFX and Sounds displayed at level up") at tier `level - 1` on
  the player; so does the zone on a level up (`Zone.Instance`), and so it does here, for a level from
  2 up to the player's own. The client waits for no other answer.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  require Logger

  @impl true
  def handle(payload, state) do
    session = state.session_data

    with {:ok, level} <- read(payload),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      Instance.replay_level_up({world_id, session[:instance_id] || 1}, guid, level)
    else
      {:error, reason} ->
        Logger.warning("Failed to parse ClientReplayLevelRequest: #{inspect(reason)}")

      _ ->
        :ok
    end

    {:ok, state}
  end

  @doc "Parse ClientReplayLevelRequest: the level to replay."
  @spec read(binary()) :: {:ok, non_neg_integer()} | {:error, term()}
  def read(payload) do
    with {:ok, level, _reader} <- PacketReader.read_uint32(PacketReader.new(payload)),
         do: {:ok, level}
  end
end
