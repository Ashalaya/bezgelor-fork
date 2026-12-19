defmodule BezgelorWorld.Scripts.SnowtronSmash do
  @moduledoc """
  The Snowtron Smash's Snowtron (public events 733 in Illium and 776 in Thayd; Creature2 70852 and
  70853): what a snowball thrown at it takes off it, and how its five minutes end.

  **What the client tables give** (derived): the event's three objectives and their texts ("Toss
  Snowballs at a piloted Snowtron 9000. Earn rewards for each hit before time runs out!", "Pilot a
  Snowtron 9000 and dodge snowballs. Earn more rewards the longer you remain in the Snowtron!", "The
  Snowtron Smash will begin shortly. Pilot a Snowtron, or toss snowballs at a piloted Snowtron to
  earn rewards!"), and the Snowtron's own spells:

    * **Toss Snowball** (Spell4 80191, "Toss Snowball - Winterfest Public Event - Vs Snowtron"): a
      0.25 s cast, 10 m reach, 3 s cooldown, the spell a player throws
      (`BezgelorWorld.Scripts.SnowtronSnowball`);
    * the Snowtron's abilities: **Speed Boost** (80189, 7 s cooldown), **Ice Blast** (80267, a 0.5 s
      cast, 8 s cooldown), **Eject** (80188), **Shield** (80190), **Grace Period** (80289) and
      **Piloted Snowtron** (80301).

  **Designed** (docs/design/designed-values.md, "Public events"): the client has no health for a
  public event unit, no damage for a snowball and no rule for who wins. So

    * a snowball thrown at the Snowtron is one hit, and it takes the one point of health the event
      counts off it (no ordinary spell of a player's does: the Snowtron is invulnerable, and a
      snowball is what the objectives ask for);
    * its health is `base + per participant x members`, so a solo player's five minutes are the same
      work as a full raid's;
    * the pilot objective (4868 / 4870) is the meter under the objective: the script opens it at the
      Snowtron's health and takes a point off it per hit;
    * when the last hit lands the pilot objective succeeds and the event is won;
    * the throwing timer (4809 / 4869) is the five-minute countdown that does not end the event by
      itself (`no_complete`): when its 300000 ms are up the Snowtron leaves, and the event is lost.

  Its own abilities are cast on the cooldowns the client's rows give (Speed Boost on itself, Ice Blast
  at the nearest player in the ring); the Eject, the Shield, the Grace Period and the Pilot spell are
  left out, as their rows give no cadence and the tables say nothing about what they did.
  """
  use BezgelorWorld.Script, creature: [70_852, 70_853]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @speed_boost 80_189
  @ice_blast 80_267

  # The countdown objective's failure time, the client's row (4809 and 4869: 300000 ms).
  @departure_ms 300_000

  # Designed (docs/design/designed-values.md, "Public events"): the health of the Snowtron, and what
  # one snowball takes off it.
  @base_health 40
  @health_per_participant 20
  @snowball_damage 1

  # The pilot objective of each capital's event (the ResourcePool the Snowtron's health is kept in).
  @pilot %{733 => 4868, 776 => 4870}

  @doc "The creature ids of the two capitals' Snowtrons."
  def snowtrons, do: [70_852, 70_853]

  @doc "The event ids the Snowtron belongs to."
  def events, do: Map.keys(@pilot)

  @doc "The pilot objective of `event_id` (the ResourcePool the Snowtron's health is kept in)."
  def pilot_objective(event_id), do: Map.get(@pilot, event_id)

  @doc "The health a Snowtron has with `members` in the event."
  def health(members), do: @base_health + @health_per_participant * max(members, 1)

  @doc "The health one snowball takes off it."
  def snowball_damage, do: @snowball_damage

  @impl true
  def on_add_to_map(ctx) do
    case running_event(ctx) do
      nil ->
        :ok

      %{id: event, members: members} ->
        max = health(members)
        pilot = pilot_objective(event)

        {[
           # A public event unit that does not fight: it cannot be killed, only snowballed.
           {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
           {:set_max_health, :self, max},
           {:public_event, :activate, event, {pilot, max}},
           {:timer, :boost, 7_000},
           {:timer, :blast, 8_000},
           {:timer, :leave, @departure_ms}
         ], %{event: event, pilot: pilot, max: max, hits: 0}}
    end
  end

  # A snowball thrown at it (`BezgelorWorld.Scripts.SnowtronSnowball`): one point off the meter the
  # pilot objective shows. The last one wins the event.
  @impl true
  def on_signal(:snowball, data, ctx) do
    with {s, setup} <- current(ctx) do
      hits = s.hits + snowball_damage()
      left = max(s.max - hits, 0)

      hit =
        [{:public_event, :drain, s.event, {s.pilot, snowball_damage(), thrower(data)}}] ++
          if(left == 0,
            do: [
              {:public_event, :succeed, s.event, s.pilot},
              {:public_event, :complete, s.event, :success},
              {:cancel_timers},
              {:despawn, :self}
            ],
            else: []
          )

      {setup ++ hit, %{s | hits: hits}}
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Its own abilities, on the cooldowns of their rows.
  @impl true
  def on_timer(:boost, _data, ctx) do
    if started?(ctx),
      do: [{:cast, :self, @speed_boost, :self}, {:timer, :boost, 7_000}],
      else: :ok
  end

  def on_timer(:blast, _data, ctx) do
    if started?(ctx),
      do: [{:cast, :self, @ice_blast, nearest_player(ctx)}, {:timer, :blast, 8_000}],
      else: :ok
  end

  # The five minutes ran out with it still standing: it leaves, and the event is lost.
  def on_timer(:leave, _data, ctx) do
    case current(ctx) do
      {s, setup} ->
        {setup ++
           [{:cancel_timers}, {:despawn, :self}, {:public_event, :complete, s.event, :failure}],
         s}

      nil ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The running Snowtron Smash of the zone (the Snowtron stands in exactly one capital's ring), with
  # its member count.
  defp running_event(ctx) do
    PublicEvents.summaries(ctx.z)
    |> Enum.find_value(fn
      {event, %{status: :active} = summary} ->
        if Map.has_key?(@pilot, event), do: %{id: event, members: Map.get(summary, :members, 0)}

      _ ->
        nil
    end)
  end

  # The script's own accounting, or a fresh one when the Snowtron was placed before the event began
  # (`designed_live_event_spawns.json`: it stands in the ring while Winterfest is on) and the event
  # has since claimed it. `setup` opens the meter for a Snowtron that never saw its event start.
  defp current(ctx) do
    case Context.state(ctx) do
      %{event: event} = s ->
        if active?(ctx, event), do: {s, []}, else: fresh(ctx)

      _ ->
        fresh(ctx)
    end
  end

  defp fresh(ctx) do
    case running_event(ctx) do
      nil ->
        nil

      %{id: event, members: members} ->
        max = health(members)
        pilot = pilot_objective(event)

        {%{event: event, pilot: pilot, max: max, hits: 0},
         [
           {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
           {:set_max_health, :self, max},
           {:public_event, :activate, event, {pilot, max}},
           {:public_event, :set, event, {pilot, max}}
         ]}
    end
  end

  # Who threw the snowball, when the signals says: the member the hit's contribution goes to.
  defp thrower(data) when is_map(data), do: Map.get(data, :player) || Map.get(data, "player")
  defp thrower(_data), do: nil

  defp started?(ctx), do: current(ctx) != nil

  defp active?(ctx, event) do
    match?(%{status: :active}, Map.get(PublicEvents.summaries(ctx.z), event))
  end

  # Ice Blast goes at whoever is nearest of those in the ring; with nobody there, it stands still.
  defp nearest_player(ctx) do
    case Context.owner(ctx) do
      %{position: at} ->
        ctx
        |> Context.players_in_range(at, 40.0)
        |> Enum.min_by(&Context.distance(&1.position, at), fn -> :self end)

      _ ->
        :self
    end
  end
end
