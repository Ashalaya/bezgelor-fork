defmodule BezgelorWorld.Scripts.SnowtronSmash do
  @moduledoc """
  The Snowtron Smash's Snowtron (public events 733 in Illium and 776 in Thayd; Creature2 70852 and
  70853): what a snowball thrown at it takes off it, and how the five minutes end.

  **What the client tables give** (derived): the event's three objectives and their texts ("Toss
  Snowballs at a piloted Snowtron 9000. Earn rewards for each hit before time runs out!", "Pilot a
  Snowtron 9000 and dodge snowballs. Earn more rewards the longer you remain in the Snowtron!", "The
  Snowtron Smash will begin shortly. Pilot a Snowtron, or toss snowballs at a piloted Snowtron to
  earn rewards!"), and the Snowtron's own spells:

    * **Toss Snowball** (Spell4 80191, "Toss Snowball - Winterfest Public Event - Vs Snowtron"): a
      0.25 s cast, 10 m reach, 3 s cooldown, three 3 m circles of 250 ms (TelegraphDamage
      15137-15139), a Proxy of 80274 "Proxy Effects 1" whose rows are its Fluff and the Proxies 80295
      ("Proxy Effects 2") and 80300 ("Snowball Reflect");
    * the Snowtron's abilities: **Eject** (80188), **Speed Boost** (80189, 7 s), **Shield** (80190,
      5 s), **Ice Blast** (80267, a 0.5 s cast, 8 s), **Grace Period** (80289) and **Piloted
      Snowtron** (80301).

  **Designed** (docs/design/designed-values.md, "Public events"): the client has no health for a
  public event unit, no damage for a snowball and no rule for who wins. So

    * a snowball thrown at the Snowtron is one hit, and it takes the one point of health the event
      counts off it (no ordinary spell of a player's does: a snowball is what the objectives ask
      for);
    * its health is `base + per participant x members`, so a solo player's five minutes are the same
      work as a full raid's;
    * the script keeps the pilot objective (4868 / 4870, type 21 ResourcePool) filled with that
      health, hit by hit: the client draws it as the meter under the objective;
    * when the last hit lands the pilot objective succeeds and the event is won;
    * the throwing timer (4809 / 4869) is the five-minute countdown that does not end the event by
      itself (`no_complete`): when it runs out the Snowtron leaves, and the event is lost.

  Its own abilities are cast on the cooldowns the client's rows give (Speed Boost, Ice Blast at the
  nearest player); the Eject, the Shield, the Grace Period and the Pilot spell are left out, as
  their rows give no cadence and the tables say nothing about what they did.
  """
  use BezgelorWorld.Script, creature: [70_852, 70_853]

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  # The Snowtron's own spells, from its Spell4 rows.
  @speed_boost 80_189
  @ice_blast 80_267

  # Designed (docs/design/designed-values.md, "Public events"): the health of the Snowtron, and what
  # one snowball takes off it.
  @base_health 40
  @health_per_participant 20

  # The pilot objective of each capital's event (the ResourcePool the Snowtron's health is kept in)
  # and the throwing timer (the five minutes its departure ends).
  @pilot %{733 => 4868, 776 => 4870}
  @throwing %{733 => 4809, 776 => 4869}

  @doc "The creature ids of the two capitals' Snowtrons."
  def snowtrons, do: [70_852, 70_853]

  @doc "The pilot objective of `event_id` (the ResourcePool the Snowtron's health is kept in)."
  def pilot_objective(event_id), do: Map.get(@pilot, event_id)

  @doc "The throwing timer of `event_id` (the five minutes the Snowtron's departure ends)."
  def throwing_objective(event_id), do: Map.get(@throwing, event_id)

  @doc "The event ids the Snowtron belongs to."
  def events, do: Map.keys(@pilot)

  @doc "The health a Snowtron has with `members` in the event."
  def health(members), do: @base_health + @health_per_participant * max(members, 1)

  @doc "The health one snowball takes off it."
  def snowball_damage, do: 1

  @impl true
  def on_add_to_map(ctx) do
    case running_event(ctx) do
      nil ->
        :ok

      %{id: event, members: members} ->
        max = health(members)

        {[
           {:set_flags, :self, %{invulnerable: true}},
           {:set_max_health, :self, max},
           {:set_health, :self, max},
           {:public_event, :activate, event, {pilot_objective(event), max}},
           {:public_event, :set, event, {pilot_objective(event), max}},
           {:timer, :boost, 7_000},
           {:timer, :blast, 8_000}
         ], %{event: event, pilot: pilot_objective(event), max: max, hits: 0}}
    end
  end

  # A hit (a snowball, or any blow it takes): one point off the meter the pilot objective shows.
  @impl true
  def on_damaged(_attacker, amount, ctx) do
    s = Context.state(ctx)

    with %{event: event} when is_integer(event) <- s,
         %{} <- running_event(ctx),
         true <- amount > 0 do
      hits = s.hits + snowball_damage()
      left = max(s.max - hits, 0)
      pilot = s.pilot

      actions =
        [{:public_event, :set, event, {pilot, left}}] ++
          if(left == 0, do: [{:public_event, :succeed, event, pilot}, {:despawn, :self}], else: [])

      {actions, %{s | hits: hits}}
    else
      _ -> :ok
    end
  end

  # Its own abilities, on the cooldowns of their rows.
  @impl true
  def on_timer(:boost, _data, ctx) do
    if Context.state(ctx), do: [{:cast, :self, @speed_boost, :self}, {:timer, :boost, 7_000}], else: :ok
  end

  def on_timer(:blast, _data, ctx) do
    if Context.state(ctx), do: [{:cast, :self, @ice_blast, nearest_player(ctx)}, {:timer, :blast, 8_000}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The five minutes ran out with it still standing: it leaves, and the event is lost.
  @impl true
  def on_public_event_objective(event, objective, :succeeded, _count, _ctx)
      when is_map_key(@throwing, event) do
    if Map.get(@throwing, event) == objective,
      do: [{:despawn, :self}, {:public_event, :complete, event, :failure}, {:cancel_timers}],
      else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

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

  # Ice Blast goes at whoever is nearest of those in the ring; with nobody there, it stands still.
  defp nearest_player(%{owner: owner} = ctx) when is_integer(owner) do
    case Context.owner(ctx) do
      %{position: at} ->
        ctx
        |> Context.players_in_range(at, 40.0)
        |> Enum.min_by(&Context.distance(&1.position, at), fn -> :self end)

      _ ->
        :self
    end
  end

  defp nearest_player(_ctx), do: :self
end
