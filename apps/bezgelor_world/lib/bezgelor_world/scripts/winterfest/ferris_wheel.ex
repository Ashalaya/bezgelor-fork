defmodule BezgelorWorld.Scripts.Winterfest.FerrisWheel do
  @moduledoc """
  The Ferris Wheel Heights: the outdoor slank station of the SuperMall in the Sky (public event
  679, world 3094).

  The Ferris Wheel Heights is one of the mall's stations: `run.stations` holds its two steps and
  `run.finished` its id, so a run draws it and plays it in its drawn place (`BezgelorWorld.PublicEvent.Run`).
  Its first step is the gather, "Everyone gather outside at the Ferris Wheel Heights" (`4567`), a
  Main objective of the client's own, like the Bargain Basement's gather. It opens when the run
  comes to it, after the stations drawn before it. When the group has gathered at its marker, the
  station opens its three objectives: the Festive Slank Nests (`4488`, optional, 140 s), the
  unique Mall Slank (`4489`, optional, 60 s) and the Festive and Nest Slanks (`4566`, count 20, the
  station's completing step). They are opened here, at the marker, rather than with the run, so the
  group gets the whole of the station's window from the moment it arrives: the two timers are the
  client's own.

  The captures are the run's `abilities`: the Festive Catcher (Spell4 77191, the client's
  "Festive Slank PO4478 - Throw") credits the capture step on a Festive Slank or a Nest Slank, and
  the Mall Slank's own objective on the unique Mall Slank. A nest is destroyed by pressing it: the
  nests carry their own activate spell (Spell4 83573, "Slank Nests - Activate"), so the zone casts
  it and the nests' objective, the client's ActivateTargetGroup row on TargetGroup 12343, counts
  the unit through the ordinary activation. Its DespawnUnit row takes the destroyed nest out of
  the world, so no nest counts twice.

  A slank can be fought as well as caught, and a killed one does not come back by itself. With none left the
  capture step could not be finished, so the script stocks the Heights: the slanks and the nests when the
  gather opens, the slanks once more when it is done, and again ten seconds after the last of them died while
  the captures are open. The slanks put back in an emptied station drop no loot.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Winterfest.Restock
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  # The Festive Slank and the Nest Slank, which the captures count, then the Mall Slank and the nests.
  @slanks [68_121, 72_562]
  @extras [68_123, 68_124, 68_140, 68_141]
  # Designed: how long the Heights stay empty.
  @refill_ms 10_000
  # The station's gather step, and the objectives it opens once the group is there.
  @gather 4567
  @station [4566, 4488, 4489]

  @impl true
  def on_public_event_objective(@event, @gather, :active, _count, ctx),
    do: Restock.missing(@slanks ++ @extras, ctx)

  def on_public_event_objective(@event, @gather, :succeeded, _count, ctx) do
    Restock.missing(@slanks, ctx) ++
      for id <- @station, do: {:public_event, :activate, @event, id}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_unit_death(%{creature_id: id}, _killer, ctx) when id in @slanks,
    do: if(empty?(ctx), do: [{:timer, :refill, @refill_ms}], else: :ok)

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer(:refill, _data, ctx) do
    if empty?(ctx) and captures_open?(ctx) do
      Restock.missing(@slanks, ctx) ++
        for(id <- @slanks, do: {:set_flags, {:creature_id, id}, %{no_loot: true}})
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp empty?(ctx), do: Enum.all?(@slanks, &(Context.creatures(ctx, &1) == []))

  # The captures are the first of the station's objectives.
  defp captures_open?(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: objectives} -> match?(%{status: :active}, objectives[hd(@station)])
      _ -> false
    end
  end
end
