defmodule BezgelorWorld.VehicleRoutes do
  @moduledoc """
  The route a quest vehicle flies with its rider (bez-2m8): "Jump into the Stinger ... and
  travel to Tempest Refuge" (4767), the Hoverbikes of Wayfarer's Passage, the Greenbough
  Guardian to Woodhaven, the city tours.

  These vehicles are Taxis (EntityType 9) whose client never gets out by itself
  (`BezgelorWorld.Zone.VehicleSeats`). No client table names where they go; the client's
  Spline2 table holds splines nothing else uses that start at the vehicle and end where its
  quest goes next. `tools/vehicle_routes/generate.py` matches them (derived) or designs a path
  (a guess) into `priv/data/vehicle_routes.json`; the rules are in its docstring and the
  numbers in docs/research/2026-10-21-quest-vehicle-routes.md.

  A ride with a route is a taxi flight (`BezgelorProtocol.TaxiFlight`): in the player's
  connection, in a copy of the vehicle (the creature, its UnitVehicle, the spawn's display and
  faction) that the zone creates where the vehicle stands (`BezgelorWorld.Zone.TaxiVehicle`):
  the takeoff, the route at the vehicle's own speed (`speed/1`: its model's run speed on the
  ground or in the air, else the taxi speed, `BezgelorWorld.Taxi.flight_speed/0`), the landing
  at the route's `destination`, where the rider is set down by the taxi's leave order. As a
  quest vehicle (`kind: :quest_vehicle`) it turns to `destination_yaw` on the way down, sets the
  rider down without waiting for a taxi's landing, and parks instead of playing the taxi's exit
  (its death: the Stinger's explodes): `BezgelorWorld.Zone.TaxiVehicle`. The world vehicle stays
  for the others. Designed: docs/design/designed-values.md ("Quest vehicles fly a route").
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Taxi

  # A route starts beside its vehicle (the generator's START_RANGE, and some slack): another
  # spawn of the same creature elsewhere has none.
  @start_range 40.0

  @doc """
  The taxi flight (`BezgelorProtocol.TaxiFlight.start/2`) for riding `unit`, a world vehicle
  of Creature2 `creature_id` in world `world_id` (`%{position, rotation, display_info,
  faction}`) whose UnitVehicle is `vehicle_id`, or nil when it has no route there.
  """
  @spec flight(non_neg_integer(), non_neg_integer(), non_neg_integer(), map()) :: map() | nil
  def flight(world_id, creature_id, vehicle_id, unit) do
    with {:ok, %{world_id: ^world_id, destination: [_, _, _] = destination} = route} <-
           Store.get_vehicle_route(creature_id),
         true <- beside?(route, unit.position),
         {:ok, [_ | _] = hops} <- hops(route) do
      %{
        splines: hops,
        origin: %{position: unit.position, rotation: Map.get(unit, :rotation)},
        destination: %{
          world_id: world_id,
          position: List.to_tuple(Enum.map(destination, &(&1 / 1))),
          rotation: {(route[:destination_yaw] || 0.0) / 1, 0.0, 0.0}
        },
        vehicle: %{
          creature_id: creature_id,
          vehicle_id: vehicle_id,
          display_info: Map.get(unit, :display_info) || 0,
          faction: Map.get(unit, :faction) || 0,
          passenger_spell4_id: nil,
          kind: :quest_vehicle
        }
      }
    else
      _ -> nil
    end
  end

  @doc """
  The route in world `world_id` boarded by using Creature2 `creature_id`, the vehicle's twin
  (`boarded_from`: a unit with an activate spell whose vehicle, of the same name, model and display,
  has no spawn and no activate spell of its own; `tools/vehicle_routes/generate.py`). Lukov's Speeder
  of "The Reaper's Harvest" (6901): using 32821 seats the rider in 33812. `:error` when none.
  """
  @spec boarded_from(non_neg_integer(), non_neg_integer()) :: {:ok, map()} | :error
  def boarded_from(creature_id, world_id) do
    case Enum.find(
           Store.list(:vehicle_routes),
           &match?(%{boarded_from: ^creature_id, world_id: ^world_id}, &1)
         ) do
      nil -> :error
      route -> {:ok, route}
    end
  end

  defp beside?(%{at: [x, _y, z]}, {ux, _uy, uz}),
    do: :math.sqrt((x - ux) ** 2 + (z - uz) ** 2) <= @start_range

  defp beside?(_route, _position), do: false

  @doc """
  The speed a route is flown at, units/s: the route's `speed` (the vehicle model's Creature2ModelInfo
  runLand on the ground, runAir in the air: `tools/vehicle_routes/generate.py`), else the taxi speed.
  `config :bezgelor_world, vehicle_route_speed: n` overrides both (tests).
  """
  @spec speed(map()) :: float()
  def speed(route) do
    case Application.get_env(:bezgelor_world, :vehicle_route_speed) || route[:speed] do
      speed when is_number(speed) and speed > 0 -> speed / 1
      _ -> Taxi.flight_speed()
    end
  end

  # The route's hops: its client splines (one-shot at the route's speed, as a taxi route's at the
  # taxi's), or its designed path.
  defp hops(%{spline_ids: [_ | _] = ids} = route) do
    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
      case Taxi.spline(id, speed(route)) do
        {:ok, spline} -> {:cont, {:ok, acc ++ [spline]}}
        _ -> {:halt, :error}
      end
    end)
  end

  defp hops(%{points: [_, _ | _] = points} = route) do
    {:ok,
     [
       %{
         points: Enum.map(points, fn [x, y, z] -> {x / 1, y / 1, z / 1} end),
         speed: speed(route)
       }
     ]}
  end

  defp hops(_route), do: :error
end
