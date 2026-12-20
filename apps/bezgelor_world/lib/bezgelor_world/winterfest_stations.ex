defmodule BezgelorWorld.WinterfestStations do
  @moduledoc """
  The Winterfest SuperMall station this server builds (public event 679, world 3094):
  BATTERIES NOT INCLUDED.

  The stations' lines of the run (their gather steps, timed goals, `alongside`, `succeed_with`,
  `may_fail`, `not_required`, `credit`) are in the event's definition (`public_event_definitions.json`);
  the units they place are in the instance document (`instances/protostar-supermall.json`, the entries
  whose ids name the station). What is left here is what the scripts need: the client's spells, the
  kinds of unit, the counts and the distances the station's rules use. Every value that is ours is in
  `docs/design/designed-values.md`, "The Winterfest mall stations".

    * **BATTERIES NOT INCLUDED** (4581, 22 toybots): the toybots stand disenergized. The station's
      ability (Spell4 80344, the client's Recharging Beam) is in the definition's `abilities`.
  """

  @event 679

  @stations %{
    batteries: %{
      world_id: 3094,
      objective: 4581,
      gather: 4562,
      timer: 4509,
      toybot: 68226,
      toybots: 22,
      placed: 23,
      recharge_spell: 80344,
      boost_spell: 80343,
      recharged_spell: 77311,
      knockdown_spell: 77731,
      center: [199.667, -862.932, 123.89]
    }
  }

  @doc "The public event."
  def event, do: @event

  @doc "A station's data, by key (`:batteries`)."
  @spec station(atom()) :: map() | nil
  def station(key), do: Map.get(@stations, key)

  @doc "Every station's data, by key."
  @spec stations() :: %{atom() => map()}
  def stations, do: @stations

  @doc "A station's centre of play, for scripts and tests."
  @spec center(atom()) :: {number(), number(), number()} | nil
  def center(key) do
    case Map.get(station(key) || %{}, :center) do
      [x, y, z] -> {x / 1, y / 1, z / 1}
      _ -> nil
    end
  end

  @doc "The Creature2 ids a station relies on: the units it counts, hits or places by kind."
  @spec creature_ids(atom()) :: [non_neg_integer()]
  def creature_ids(key) do
    data = station(key) || %{}

    named =
      for field <- [:toybot, :board],
          is_integer(data[field]),
          do: data[field]

    (named ++ Map.values(Map.get(data, :gifts, %{}) || %{}))
    |> Enum.uniq()
    |> Enum.sort()
  end
end
