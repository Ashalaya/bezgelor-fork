defmodule BezgelorWorld.Scripts.BodyInTheSnow do
  @moduledoc """
  "Body in the Snow" (quest 3689, Northern Wilds): the player digs out a body in the snow on the
  slope above the Landing Site (Body in the Snow, Creature2 12545). When the quest is done, the
  Buried Survivor (Creature2 12549, "Northern Wilds - 1 - Q3689 - Quest NPC - Buried Survivor")
  climbs out where the body lay, walks down the slope and goes after his last point, as retail
  played it (the owner's account, 2026-12-11).

  The capture has no Buried Survivor and no spline for him. His walk is the Jabbithole archive's
  sightings of him (retail 2014-2016, 8 rows, archive creature 6167), ordered down the slope and
  with whole metres made metre centres (the archive cuts toward zero: x + 0.5, y - 0.5,
  z - 0.5). Each completion spawns its own survivor for the player who finished the quest.
  The speed is 9 m/s (a community tester, 2026-12-11, from retail; before: the escort routes' walk, 4 m/s); how long he
  stays at the end is designed.
  Designed (docs/design/designed-values.md, "The Buried Survivor of Body in the Snow").
  """
  use BezgelorWorld.Script, quest: 3689

  @quest 3689
  @completed 3
  @survivor 12_549
  @speed 9.0
  @park_ms 2_000

  # The body (12545, spawn 269) at 3993.3, -653.9, -5674.0, then down the slope to where the
  # archive saw him last.
  @path [
    {3993.5, -653.5, -5674.5},
    {3983.5, -657.5, -5677.5},
    {3975.5, -664.5, -5672.5},
    {3968.5, -679.5, -5652.5},
    {3973.5, -685.5, -5647.5},
    {3976.5, -687.5, -5644.5}
  ]

  @doc "The survivor's walk, from the body to his last point."
  def path, do: @path

  @doc "The survivor's Creature2 id."
  def survivor, do: @survivor

  @impl true
  def on_load(_ctx), do: {[], %{n: 0}}

  @impl true
  def on_quest_state_change(_player, @quest, @completed, old, ctx) when old != @completed do
    s = state(ctx) || %{n: 0}
    n = s.n + 1
    tag = {:buried_survivor, n}
    [start, next | _] = @path

    actions = [
      {:spawn, @survivor, start, %{tag: tag, yaw: yaw(start, next)}},
      {:set_flags, {:spawned, tag}, %{passive: true}}
      | walk(tag, 1)
    ]

    {actions, %{s | n: n}}
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_timer({:leg, tag, leg}, _data, _ctx) do
    if leg < length(@path) - 1,
      do: walk(tag, leg + 1),
      else: [{:timer, {:gone, tag}, @park_ms}]
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(_name, _data, _ctx), do: :ok

  # Walk to point `leg`; check back when he should be there.
  defp walk(tag, leg) do
    from = Enum.at(@path, leg - 1)
    to = Enum.at(@path, leg)
    ms = max(round(flat(from, to) / @speed * 1000), 50)
    [{:move_to, {:spawned, tag}, to, @speed}, {:timer, {:leg, tag, leg}, ms}]
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  # The facing from `a` to `b` (the client's yaw: atan2(-dx, -dz)).
  defp yaw({ax, _, az}, {bx, _, bz}), do: :math.atan2(-(bx - ax), -(bz - az))
end
