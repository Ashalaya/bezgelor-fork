defmodule BezgelorWorld.GodMode do
  @moduledoc """
  God mode for testing (`/c death god`): the players in it take no damage
  (`BezgelorWorld.Zone.Instance` checks `on?/1` before it lowers a player's health).

  Kept in the application environment, keyed by the player's entity guid, so it lasts
  across zones until the player logs out or disconnects (`Zone.Instance`, on the
  `leave_status` call the connection makes then) or the server restarts.
  """

  @key :god_mode

  @doc "Whether the player `guid` is in god mode."
  @spec on?(integer()) :: boolean()
  def on?(guid),
    do: MapSet.member?(Application.get_env(:bezgelor_world, @key, MapSet.new()), guid)

  @doc "Put the player `guid` in god mode (`true`) or take it out (`false`)."
  @spec set(integer(), boolean()) :: :ok
  def set(guid, on) do
    set = Application.get_env(:bezgelor_world, @key, MapSet.new())
    set = if on, do: MapSet.put(set, guid), else: MapSet.delete(set, guid)
    Application.put_env(:bezgelor_world, @key, set)
  end
end
