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
  """
  use BezgelorWorld.Script, map: 3094

  @event 679
  # The station's gather step, and the objectives it opens once the group is there.
  @gather 4567
  @station [4566, 4488, 4489]

  @impl true
  def on_public_event_objective(@event, @gather, :succeeded, _count, _ctx) do
    for id <- @station, do: {:public_event, :activate, @event, id}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok
end
