defmodule BezgelorWorld.Where do
  @moduledoc """
  `/c where`: the character's exact position, the world, the WorldZone and the instance, as one line to paste.

  Built for the height checks of designed units: a tester stands on the floor beside a unit, types `/c where`
  and pastes the line, so the floor's height is measured, not inferred from a marker. Read-only: it reads the
  zone's record of the character's position and changes nothing. The line also gives the teleport form
  (`/c teleport coordinates x y z world`) that puts the character back on the same spot.
  """

  alias BezgelorData.ZoneMap
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  @doc "The line for a session (its `world_id`, `entity_guid`, and optional `instance_id`)."
  @spec line(map()) :: String.t()
  def line(session) do
    world_id = session[:world_id]
    instance_id = session[:instance_id] || 1

    case ZoneInstance.player_position({world_id, instance_id}, session[:entity_guid]) do
      {x, y, z} ->
        zone =
          case ZoneMap.zone_at(world_id, {x, y, z}) do
            {:ok, id} -> id
            other -> other
          end

        format(world_id, zone, {x, y, z}, instance_id)

      nil ->
        "You are not in a zone, so there is no position to show."
    end
  end

  @doc "The line for a position (pure)."
  @spec format(non_neg_integer(), term(), {number(), number(), number()}, term()) :: String.t()
  def format(world_id, zone, {x, y, z}, instance_id) do
    "Position: x #{f(x)} y #{f(y)} z #{f(z)} | world #{world_id} | zone #{zone} | instance #{instance_id}. " <>
      "Teleport here: /c teleport coordinates #{f(x)} #{f(y)} #{f(z)} #{world_id}"
  end

  defp f(value), do: :erlang.float_to_binary(value * 1.0, decimals: 3)
end
