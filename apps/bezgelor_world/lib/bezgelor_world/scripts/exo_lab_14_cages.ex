defmodule BezgelorWorld.Scripts.ExoLab14Cages do
  @moduledoc """
  Caged Science (5261), Exo-Lab 14 in Algoroc: "Free the XAS Scientists" with the Cage Panels (35249). In retail the
  Eldan Cage (23556) beside the panel goes when the panel is used, and its XAS Scientist (23437-23439) runs off and is
  gone (a client test). The cages and the scientists are designed spawns (`designed_scenery.json`); the panel's own
  activation counts the step as before.

  When a player on the quest uses a panel, the nearest cage within 12 m and its scientist are found; the cage is
  removed, the scientist runs 15 m towards the lab's middle and is removed 3 s later. A minute later the cage and its
  scientist stand again for the next player (a copy at the same place and facing). Which way the scientist runs, its
  speed, and the minute are designed.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quest 5261
  @panel 35_249
  @cage 23_556
  @scientists [23_437, 23_438, 23_439]
  @reach 12.0
  @run_to {5150.0, -1226.6, -4210.0}
  @run 15.0
  @run_speed 6.0
  @gone_ms 3_000
  @back_ms 60_000

  def back_ms, do: @back_ms

  # The cage comes back as the designed one stands: a SimpleCollidable (entity type 32), which players cannot walk
  # into.
  @collidable 32

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @panel} = panel, kind, ctx)
      when kind in [:activate, :plain] do
    with 1 <- Context.quest_state(ctx, guid, @quest),
         {_, _, _} = at <- Map.get(panel, :position),
         %{} = cage <- nearest(ctx, at, [@cage]),
         %{} = scientist <- nearest(ctx, cage.position, @scientists, 2.0) do
      free(cage, scientist)
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:gone, guid}, _data, _ctx), do: [{:despawn, guid}]

  def on_timer({:back, n}, {cage, scientist}, _ctx) do
    [
      {:spawn, cage.creature_id, cage.position,
       %{
         tag: {:cage, n},
         yaw: yaw(cage),
         faction: cage.faction,
         level: cage.level,
         entity_type: @collidable
       }},
      {:spawn, scientist.creature_id, cage.position,
       %{tag: {:scientist, n}, yaw: yaw(cage), faction: scientist.faction, level: scientist.level}}
    ]
  end

  defp free(cage, scientist) do
    n = cage.guid
    to = away(cage.position)

    [
      {:despawn, cage.guid},
      {:set_flags, scientist.guid, %{passive: true}},
      {:move_to, scientist.guid, to, @run_speed},
      {:timer, {:gone, scientist.guid}, @gone_ms},
      {:timer, {:back, n}, @back_ms,
       {Map.take(cage, [:creature_id, :position, :rotation, :faction, :level]),
        Map.take(scientist, [:creature_id, :faction, :level])}}
    ]
  end

  # 15 m from the cage towards the lab's middle.
  defp away({x, y, z} = from) do
    {tx, _ty, tz} = @run_to
    d = max(Context.distance(from, @run_to), 0.001)
    {x + (tx - x) / d * @run, y, z + (tz - z) / d * @run}
  end

  defp yaw(%{rotation: {yaw, _, _}}), do: yaw
  defp yaw(%{rotation: [yaw | _]}), do: yaw
  defp yaw(_), do: 0.0

  defp nearest(ctx, at, ids, reach \\ @reach) do
    ctx
    |> Context.creatures_in_range(at, reach)
    |> Enum.filter(&(&1.creature_id in ids and &1.alive?))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end
end
