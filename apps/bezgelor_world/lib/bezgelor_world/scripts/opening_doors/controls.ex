defmodule BezgelorWorld.Scripts.OpeningDoors.Controls do
  @moduledoc false

  alias BezgelorData.Instances

  @terminals %{
    48_304 => 1740,
    48_303 => 1743,
    48_302 => 1742,
    48_305 => 1747,
    48_306 => 1777,
    48_307 => 1778,
    48_979 => 1750,
    48_980 => 1752
  }
  @decanters %{48_370 => 1748, 51_159 => 1802}
  @panels Map.take(@terminals, [48_306, 48_307])
  @elemental Map.merge(@panels, @decanters)
  @monitor 65_355
  @earth_room 39_015

  def terminal(id), do: @terminals[id]
  def decanter(id), do: @decanters[id]

  # Check a press before its animation and again when the activation lands.
  # Only one decanter pack can be alive in this room, even for a group.
  def blocked?(runs, guid, id, unit) do
    case @elemental[id] do
      nil ->
        false

      objective ->
        not match?(%{objectives: %{^objective => %{status: :active}}}, runs[guid]) or
          (is_map_key(@decanters, id) and
             (get_in(runs, [:fights, @earth_room]) != nil or
                get_in(runs, [:spent, guid, objective]) == unit))
    end
  end

  # PRP_Floor_Pod_Prison_000's arms spread during AP_State1_State2 (3 s)
  # and fold back during AP_State2_State1. A pack is shared by the room.
  def open(pod), do: [{:stand_state, pod, 5}]
  def close(nil), do: []
  def close(pod), do: [{:stand_state, pod, 4}]

  def hide(guid, objective) do
    for {id, ^objective} <- @elemental, action <- spent_control(guid, id), do: action
  end

  # Spell4 47713 and 52413 use visual 23986 (State0 -> State1, red).
  # The Water/Air activation prerequisite still passes during the holdout.
  # Replace the panel for this player with the same display on a monitor
  # that has no activation spell. Keep its prop binding and pose on reload.
  defp spent_control(guid, id) do
    hidden = {:hide_from, guid, {:creature_id, id}}

    with true <- is_map_key(@panels, id),
         panels = Instances.spawns(Instances.for_world(2173), :normal),
         %{} = panel <- Enum.find(panels, &(&1.creature_id == id)) do
      tag = monitor(guid, id)
      who = {:spawned, tag}

      [
        hidden,
        {:despawn, who},
        {:spawn, @monitor, panel.position,
         tag: tag,
         only_for: guid,
         entity_type: panel.entity_type,
         display_info: panel.display_info,
         active_prop_id: panel.active_prop_id,
         yaw: panel.yaw,
         faction: panel.faction1,
         stand_state: 4},
        {:set_flags, who,
         %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
        {:auto_attack, who, false}
      ]
    else
      _ -> [hidden]
    end
  end

  defp monitor(guid, id), do: {:spent_monitor, guid, id}

  def stop(guid) do
    for {id, _} <- @panels, do: {:despawn, {:spawned, monitor(guid, id)}}
  end

  def restore(guid) do
    for {id, _} <- @elemental, do: {:show_to, guid, {:creature_id, id}}
  end

  # The connection's hidden set does not survive a teleport or a reconnect.
  def replay(guid, {:rescuing, event}, spent), do: replay(guid, event, spent)

  def replay(guid, event, spent) do
    Enum.flat_map(@elemental, fn {id, objective} ->
      cond do
        event.objectives[objective].status == :succeeded -> spent_control(guid, id)
        unit = spent[objective] -> [{:hide_from, guid, unit}]
        true -> []
      end
    end)
  end
end
