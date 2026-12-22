defmodule BezgelorWorld.LiveEvents.SafeSpots do
  @moduledoc """
  Where a player goes who would stand inside a live event's decoration (docs/design/live-events.md, "The
  city plugs"). A plug (`BezgelorWorld.LiveEvents.Plugs`) puts solid things, snow beds above all, where the
  plain city has walkable floor, and with flag 1 other ground; and it walls in places that stay free
  themselves. Who logged out on such a place, or stands there when the event begins, would be shut in.

  `designed_live_event_safe_spots.json` lists those places per socket, with the nearest free place for each:

      "1967": {"flags": 62, "targets": [[x, y, z]], "places": [[iz, ix0, ix1, y_lo, y_hi, target]]}

  A place is a run of cells of `cell` metres along x (`ix0..ix1`, in the row `iz` of cells) between two
  heights; `target` is an index into `targets`. The list alone decides: whoever is on a listed place is
  moved, whatever is there, and a place that is not listed moves nobody. A list counts
  only while its socket's plug is there with the flags the list was worked out for.

  - A login, and a teleport or the way out of an instance into the city: `arrival/1`
    (`BezgelorWorld.Instances`). A GM's teleport goes where it says.
  - Standing there when the plugs come up: `find/2` (`BezgelorWorld.Zone.LiveEventPlugs`).
  """

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.Plugs

  @type position :: {number(), number(), number()}
  @type spots :: %{
          cell: number(),
          sockets: %{
            pos_integer() => %{
              flags: 1..63,
              places: %{{integer(), integer()} => [{number(), number(), position()}]}
            }
          }
        }

  @doc "The decoded file, by socket and cell."
  @spec parse(map()) :: spots()
  def parse(json) do
    sockets =
      for {socket, %{"flags" => flags, "targets" => targets, "places" => places}} <-
            json["sockets"] || %{},
          into: %{} do
        targets = targets |> Enum.map(&List.to_tuple/1) |> List.to_tuple()

        cells =
          for [iz, ix0, ix1, low, high, target] <- places, ix <- ix0..ix1//1 do
            {{ix, iz}, {low, high, elem(targets, target)}}
          end

        {String.to_integer(socket),
         %{flags: flags, places: Enum.group_by(cells, &elem(&1, 0), &elem(&1, 1))}}
      end

    %{cell: json["cell"] || 2, sockets: sockets}
  end

  @doc "The free place for a player at `position` once the plugs `rows` are there; nil where it can stay."
  @spec find([Plugs.row()], position()) :: position() | nil
  def find([], _position), do: nil

  def find(rows, {x, y, z}) do
    %{cell: size, sockets: sockets} = LiveEvents.safe_spots()
    cell = {floor(x / size), floor(z / size)}

    Enum.find_value(rows, fn %{socket_id: socket, flags: flags} ->
      with %{flags: ^flags, places: %{^cell => places}} <- sockets[socket] do
        Enum.find_value(places, fn {low, high, spot} -> if y >= low and y <= high, do: spot end)
      else
        _ -> nil
      end
    end)
  end

  @doc "The `location` of somebody arriving in an open world, off a place its live events' plugs take up."
  @spec arrival(map()) :: map()
  def arrival(%{source: :gm} = location), do: location

  def arrival(%{world_id: world_id, position: {_, _, _} = position} = location) do
    if (Map.get(location, :instance_id) || 1) == 1 do
      case find(LiveEvents.plugs(world_id), position) do
        nil -> location
        spot -> %{location | position: spot}
      end
    else
      location
    end
  end

  def arrival(location), do: location
end
