defmodule BezgelorWorld.Scripts.ProtostarWinterfestMapScript do
  @moduledoc """
  The Protostar Winterfest SuperMall (world 3094): the run of its stations, public event 679, and
  Phineas Rotostar's welcome.

  Arriving starts the event (`docs/design/live-events.md`); the definition's first step is the
  greeter, which gathers the group at its marker (`BezgelorWorld.Zone.PublicEvents`). Every arrival
  also plays `BezgelorWorld.Cinematic.ProtostarHolidayIntro`, the welcome, once.

  The run ends when its players leave: the last player out stops event 679 (quietly, so nobody is
  sent a failure), and the next arrival starts a fresh one. A player who left in the middle of the
  run, or a group that died, leaves nothing behind: the event is an instance-wide one, and the
  instance keeps no state of its own between arrivals.

  A shopper who only reloads this instance (the Holo-Crypt wake is a world change into the same one,
  `BezgelorWorld.Zone.DeathHooks`) has not left: the run stays for them. If nobody is inside a minute
  later, the loading screen was not passed, and the run ends then.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  # Papa Phineas, the Protostar Mall Announcer (creature 68307, the speaker the stations use), says the
  # closing line when the run completes (recordings D and F).
  @announcer 68_307
  @closing_line 638_728
  # Designed: how long an empty mall keeps its run for a shopper who is reloading it.
  @return_ms 60_000

  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    actions = [{:cinematic, guid, BezgelorWorld.Cinematic.ProtostarHolidayIntro}]

    if running?(ctx) do
      actions
    else
      actions ++ [{:public_event, :start, @event}]
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx),
    do: [{:timer, :returned, @return_ms}]

  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    # Still somebody inside, or nobody at all (a reset already took the event): nothing to do.
    case Context.players(ctx) do
      [%{guid: ^guid}] -> [{:public_event, :stop, @event, :reset}]
      _ -> :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer(:returned, _data, ctx) do
    if running?(ctx) and Context.players(ctx) == [],
      do: [{:public_event, :stop, @event, :reset}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, :success, _ctx),
    do: [{:talking_head, :players, {:text, @closing_line, @announcer}}]

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp running?(ctx) do
    Map.has_key?(PublicEvents.get(ctx.z).events, @event)
  end
end
