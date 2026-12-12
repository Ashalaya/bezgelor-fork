defmodule BezgelorWorld.Scripts.OutpostM13Asteroids do
  @moduledoc """
  Outpost M-13's surface: asteroids keep falling near the group from the moment
  the Exit Panel sets it down (262 succeeded) until the event ends, as in
  retail (a community tester: "asteroids keep striking here, as on Farside").

  The client's own pieces: Creature2 30936 "W1319 - Asteroid - Hazard" is the
  unit the strike comes from, Spell4 34578 "W1319 - Asteroid - Hazard" the
  strike (3.3 s cast, a hit of 5.5 and one of 0.5, 2.5 s of control loss and a
  knock back). Every 6 to 12 s one falls 2 to 10 m from a random living player
  on the surface (not in the mine: the hive lies north of z 290); the unit goes
  6 s later. The timing, the distance and the mine's edge are ours (designed).
  """
  use BezgelorWorld.Script, map: 1319

  alias BezgelorWorld.Script.Context

  @event 108
  # "Go to the asteroid surface": the Exit Panel was used.
  @surface_objective 262

  @hazard 30_936
  @strike 34_578
  @level 14
  # (the hive's faction: hostile to both factions, so the strike takes the group)
  @faction 245

  @every_ms {6_000, 12_000}
  @first_ms 5_000
  @near {2.0, 10.0}
  @cast_after_ms 200
  @clear_after_ms 6_000
  # The mine (hive and queen) lies north of this line; no asteroids fall in it.
  @mine_z 290.0
  # A few strikes may be on the way at once: each has its own tag, used by turns.
  @slots [:asteroid_0, :asteroid_1, :asteroid_2, :asteroid_3]

  defp initial, do: %{active: false, next: 0}
  defp current(ctx), do: Context.state(ctx) || initial()

  @impl true
  def on_public_event_objective(@event, @surface_objective, :succeeded, _count, ctx) do
    s = current(ctx)
    if s.active, do: :ok, else: {[{:timer, :asteroid, @first_ms}], %{s | active: true}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, ctx) do
    s = current(ctx)
    {[{:cancel_timer, :asteroid}] ++ for(tag <- @slots, do: {:despawn, {:spawned, tag}}), %{s | active: false}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer(:asteroid, _data, ctx) do
    s = current(ctx)

    cond do
      not s.active ->
        :ok

      true ->
        next = [{:timer, :asteroid, between(@every_ms)}]

        case Enum.filter(Context.players(ctx), &on_surface?/1) do
          [] ->
            next

          players ->
            target = Enum.random(players)
            tag = Enum.at(@slots, rem(s.next, length(@slots)))

            {[
               {:despawn, {:spawned, tag}},
               {:spawn, @hazard, near(target.position), %{tag: tag, level: @level, faction: @faction}},
               {:timer, {:fall, tag}, @cast_after_ms},
               {:timer, {:clear, tag}, @clear_after_ms}
             ] ++ next, %{s | next: s.next + 1}}
        end
    end
  end

  def on_timer({:fall, tag}, _data, _ctx),
    do: [{:set_flags, {:spawned, tag}, %{passive: true}}, {:cast, {:spawned, tag}, @strike, :self}]

  def on_timer({:clear, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(_name, _data, _ctx), do: :ok

  @doc false
  def on_surface?(%{alive?: true, position: {_x, _y, z}}), do: z < @mine_z
  def on_surface?(_player), do: false

  defp near({x, y, z}) do
    {lo, hi} = @near
    angle = :rand.uniform() * 2 * :math.pi()
    r = lo + :rand.uniform() * (hi - lo)
    {x + r * :math.cos(angle), y, z + r * :math.sin(angle)}
  end

  defp between({lo, hi}), do: lo + :rand.uniform(hi - lo + 1) - 1
end
