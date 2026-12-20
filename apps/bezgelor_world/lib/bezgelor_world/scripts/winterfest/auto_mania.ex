defmodule BezgelorWorld.Scripts.Winterfest.AutoMania do
  @moduledoc """
  The AutoMania station of the SuperMall (world 3094, public event 679): "Checkout and examine all the
  mount displays before the time runs out" (4527, 210 s), at the upstairs store where the group
  gathers inside (4526), examines the mount displays (4568, 18 activations of TargetGroup 12429) and
  the Chua mount display (5102), "while avoiding the Salesbots and Helperbots".

  The client's rows give the station: the store's bots are Creature2 68266, 72461, 72464 and 72468
  ("Overly Friendly Salesbot") and 68286 ("Hyper-Helpful Helperbot"), all of the AutoMania store
  (their descriptions name PO4483 AutoMania), and the displays are the six units of TargetGroup 12429
  (68507, 68508, 68509, 68510, 68511 and 68513, 68509 being the Chua display).

  What the client does not say, and what is designed here (`docs/design/designed-values.md`, "The
  AutoMania station"):

    * the bots stand in the mall on Faction2 219 ("Friendly To All") and the station puts them on
      Faction2 218 ("Hates Player") while its display count runs, so no other station of the run is
      attacked (the client's rows give the four Salesbots 218 and the Helperbot 219; 219 in the mall
      is our placement, see the designed-values entry);
    * while hostile they walk a circuit of the store floor at #{3.0} m/s and fight what they meet;
    * when the station is over (its count done, its 210 s gate failed, or the run ended) they stop,
      drop their fight and stand on the mall's faction again where they halted, with the circuit off
      their AI so no idle tick walks them on;
    * the optional "Don't die from the Salesbots and Helperbots" (4525) is credited for display and
      gates nothing: the bots go on attacking until the count is done or the gate fails;
    * a station whose 210 s gate ran out is closed: the display count and the Chua display are made
      done so the run goes on to its next step (as the Bargain Basement does), and "don't die" is
      failed, not credited. The gate is the station's time goal (`run.time_goals`), so the run does
      not count the closed station as won and pays nothing for it.
  """
  use BezgelorWorld.Script, public_event: 679

  alias BezgelorWorld.Script.Context

  @event 679
  @displays 4568
  @chua 5102
  @gate 4527
  @no_deaths 4525
  @salesbots [68_266, 72_461, 72_464, 72_468]
  @helperbot 68_286
  @bots @salesbots ++ [@helperbot]

  # The mall's own faction for its cast, and the client's hostile one for the station.
  @friendly 219
  @hostile 218
  @tick_ms 1_000
  @roam_speed 3.0

  # The circuit the bots walk in the store: the floor the displays of TargetGroup 12429 stand on.
  @circuit [
    {570.0, -884.2, 440.0},
    {592.0, -884.2, 440.0},
    {592.0, -884.2, 456.0},
    {570.0, -884.2, 456.0}
  ]

  @doc "The station's bots (Creature2 ids)."
  def bots, do: @bots

  @doc "The circuit the bots walk while the station runs."
  def circuit, do: @circuit

  @doc "The faction the mall's bots stand on (Friendly To All)."
  def friendly_faction, do: @friendly

  @doc "The faction the station puts the bots on (Hates Player)."
  def hostile_faction, do: @hostile

  @doc "The pace the bots walk their circuit at (metres per second)."
  def roam_speed, do: @roam_speed

  @doc """
  Are the bots out for these objective statuses (`%{objective_id => status}`)? They are while the
  display count runs and its 210 s gate has not run out.
  """
  def raiding?(statuses) when is_map(statuses),
    do: Map.get(statuses, @displays) == :active and Map.get(statuses, @gate) != :failed

  def raiding?(_statuses), do: false

  @doc """
  The actions that close the station from its objectives' statuses (`%{objective id => status}`):
  when the gate has run out with the display count still open, the optional "don't die" is failed
  and the count and the Chua display are made done, so the run goes on. The run does not count the
  station as won (the gate is its time goal). Nothing otherwise.
  """
  @spec closing(map()) :: [tuple()]
  def closing(statuses) do
    if Map.get(statuses, @gate) == :failed and Map.get(statuses, @displays) == :active do
      fail_optional =
        if Map.get(statuses, @no_deaths) == :active,
          do: [{:public_event, :fail, @event, @no_deaths}],
          else: []

      fail_optional ++
        [
          {:public_event, :succeed, @event, @displays},
          {:public_event, :succeed, @event, @chua}
        ]
    else
      []
    end
  end

  # The gate's own failure (its 210 s ran out) closes the station at once.
  @impl true
  def on_objective_status(@gate, _count, ctx) do
    case closing(station(ctx)) do
      [] -> :ok
      actions -> actions
    end
  end

  def on_objective_status(_objective_id, _count, _ctx), do: :ok

  @impl true
  def on_load(_ctx), do: {[{:timer, :tick, @tick_ms}], %{out?: false}}

  # The run ended (its last player left, the event was reset): whatever the bots were doing, they are
  # the mall's cast again where they stand, with no circuit left to walk.
  @impl true
  def on_unload(_ctx), do: stand_down()

  # Every second while the event runs: the bots come out for the display count and go back to the
  # mall's cast when the station is over (or the event does not run at all).
  @impl true
  def on_timer(:tick, _data, ctx) do
    s = station(ctx)
    state = Context.state(ctx)

    cond do
      raiding?(s) and not state.out? -> {hostile() ++ again(), %{out?: true}}
      not raiding?(s) and state.out? -> {stand_down() ++ again(), %{out?: false}}
      true -> {again(), state}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The station's objectives' statuses of the running event (an empty map when it does not run).
  defp station(ctx) do
    case BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event] do
      %{} = event -> Map.new(event.objectives, fn {id, o} -> {id, o.status} end)
      _ -> %{}
    end
  end

  # The station opens: the bots take the client's hostile faction and walk the store's circuit.
  defp hostile do
    factions = for id <- @bots, do: {:set_faction, {:creature_id, id}, @hostile}

    circuits =
      for id <- @bots,
          do: {:patrol, {:creature_id, id}, @circuit, speed: @roam_speed, pause_ms: 1_500}

    factions ++ circuits
  end

  # The next look at the station.
  defp again, do: [{:timer, :tick, @tick_ms}]

  defp stand_down do
    stops = for id <- @bots, do: {:stop, {:creature_id, id}}
    evades = for id <- @bots, do: {:evade, {:creature_id, id}}
    factions = for id <- @bots, do: {:set_faction, {:creature_id, id}, @friendly}
    stops ++ evades ++ standing_still() ++ factions
  end

  # The circuit off their AI. `{:stop, ...}` halts the leg under way only: the AI keeps
  # `patrol_enabled` and its four points, and the next idle tick starts the tour again
  # (`BezgelorCore.AI`, an idle creature with a patrol). Re-issuing the patrol with a single point
  # leaves `patrol_waypoints` of length 1, and `AI.new/2` enables a patrol only from two points up:
  # a halted bot is an ordinary idle creature where it halted, and its next look at the station
  # finds it there. A bot the zone does not hold takes no AI (there is nothing to rebuild).
  defp standing_still do
    # (a point of the circuit: the tour is one point long and is never walked)
    for id <- @bots, do: {:patrol, {:creature_id, id}, [hd(@circuit)], speed: @roam_speed}
  end
end
