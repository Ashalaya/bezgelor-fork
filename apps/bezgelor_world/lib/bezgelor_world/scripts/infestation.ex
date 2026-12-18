defmodule BezgelorWorld.Scripts.Infestation do
  @moduledoc """
  Infestation (world 1232, a shiphand for level 19 and up): NexusForever `InfestationMapScript`, an `EventBaseContentMapScript` for
  public event 95, with the rest as designed in `docs/research/2026-10-13-shiphands.md`.

  The mission: the Blue Sparrow docks with the X-82 cargo ship, whose cargo is infested with Dracus parasites. Close the vents on
  the Blue Sparrow and board; seal six hull breaches (and rescue the shiphands trapped by them); kill the Lumbering Parasites
  of the cargo bay; find medical supplies; find the medical bay and defend it; kill the Cyclopean Parasite. The optional objectives
  (the rescue, healing the contaminated shiphands, six tagged cargo containers, the 18 minute timer) make the medal.
  """
  use BezgelorWorld.Scripts.Shiphand, world: 1232, event: 95, name: "Infestation"
end

defmodule BezgelorWorld.Scripts.Infestation.Event do
  @moduledoc """
  Infestation's public event 95: each phase's creatures come in as its step begins, and the instance document's `shiphand` block
  does the rest (`BezgelorWorld.Scripts.Shiphand.phase/3`).
  """
  use BezgelorWorld.Scripts.Shiphand.Phases, world: 1232, event: 95
end

defmodule BezgelorWorld.Scripts.InfestationDoors do
  @moduledoc """
  Infestation's three doors. The client keeps each of its map's door props (PRP_Shiphand_Door_000.m3) shut until a door
  unit bound to it says it is open: the instance document puts a Creature2 22494 "Shiphand Door - W1232" on each, by
  ActivePropId, shut (derived: the client's area files).

    * 1070889, the airlock from the Blue Sparrow to the cargo ship: opens by itself when the three vents are closed
      (objective 228 succeeded; a community tester on retail);
    * 2209465 (the Cargo Bay to the Medical Hallway): opens when the hull breaches are sealed (1007 succeeded; guess);
    * 1070904 (the hallway to the Medical Bay): opens at its panel (`Scripts.InfestationShip`; a community tester on
      retail).
  """
  use BezgelorWorld.Script, map: 1232

  alias BezgelorWorld.Script.Context

  @event 95
  @door 22_494
  @airlock {0.01, -497.2, 100.75}
  @to_hallway {-72.39, -512.68, 139.18}

  @doc "The doors each objective opens: `%{objective_id => [position of the door]}`."
  def opens, do: %{228 => [@airlock], 1007 => [@to_hallway]}

  @impl true
  def on_public_event_objective(@event, objective, :succeeded, _count, ctx) do
    case Map.get(opens(), objective) do
      nil -> :ok
      places -> for at <- places, guid <- door_at(ctx, at), do: {:door, guid, :open}
    end
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # (the door unit standing on that prop: within a metre of it)
  defp door_at(ctx, at), do: for(d <- Context.creatures(ctx, @door), Context.distance(d.position, at) <= 1.0, do: d.guid)
end
