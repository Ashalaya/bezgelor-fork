defmodule BezgelorWorld.Scripts.DeraduneRockDoors do
  @moduledoc """
  The Rock Doors of Deradune (world 22; GitHub #1712): Creature2 10772 "Deradune Rock Door", three captured door
  objects (entity type 4) on map props 245266 and 245267 (the two ends of Witchrock Passage, above the Moodie camp
  of Deadwind Hollow) and 1787911 (by Bloodtalon Perch). Nothing opened them: the entrance of Witchrock Passage
  stayed shut, and with it the start of the race challenge "The Witchrock Passage" (Challenge 416), which is inside.

  Each door has a switch on each side, all with the activate spell 34506 "Activate - Deradune - Explorer Doors" (an
  Activate and a RavelSignal to retail's script):

    * by Bloodtalon Perch, the captured "Hidden Switch Entrance" (35814, 6.6 m outside) and "Door Switch Exit"
      (35815, 15 m inside);
    * in Witchrock Passage, the captured "Deadwind Cave - Exit - Sub-Mission" (10843), 14 to 16 m inside each door.
      Its "Entrance" (10844) has no capture: its AnimState prerequisite 2613 is the Explorer path (PrerequisiteType
      52, value 3), so it is drawn usable for Explorers only, and a capture by another path would not have used it.

  `Zone.Creatures` spawns the doors shut (`@scripted_doors`). This script spawns the two Witchrock entrances and
  opens the door nearest a switch (within `reach/0`) when the switch is used, by either activation packet.

  Designed (docs/design/designed-values.md, "The Deradune Rock Doors"): where the Witchrock entrances stand (6.6 m
  outside their door, on the line from the inner switch through the door, as the Bloodtalon entrance stands from
  its door), and how long a door stays open (`open_ms/0`, 60 s, renewed by every use, as the First Strike Mine
  Explorer Door's). Logs `[RockDoor]`.
  """
  use BezgelorWorld.Script, map: [22]

  require Logger

  alias BezgelorWorld.Script.Context

  @door 10_772
  @entrance 10_844
  @switches [10_843, 10_844, 35_814, 35_815]
  @open_ms 60_000
  @reach 25.0

  # The Witchrock Passage entrances (10844), 6.6 m outside the doors on props 245266 and 245267.
  @entrances [
    {{-5684.47, -910.5, -1517.14}, -1.803},
    {{-6013.62, -1005.28, -1494.91}, 2.009}
  ]

  @doc "How long a door stays open after a switch is used (ms)."
  def open_ms, do: @open_ms

  @doc "How far from a switch its door may stand (m)."
  def reach, do: @reach

  @doc "Where the Witchrock Passage entrances are spawned: `[{position, yaw}]`."
  def entrances, do: @entrances

  @impl true
  def on_load(_ctx) do
    spawns =
      for {{pos, yaw}, n} <- Enum.with_index(@entrances),
          do: {:spawn, @entrance, pos, %{tag: {:entrance, n}, yaw: yaw, entity_type: 10}}

    {spawns, %{uses: %{}}}
  end

  @impl true
  def on_activate(player, %{creature_id: switch, position: at}, kind, ctx)
      when switch in @switches and kind != :scan do
    case nearest_door(ctx, at) do
      nil ->
        :ok

      door ->
        s = Context.state(ctx)
        uses = Map.get(s.uses, door, 0) + 1

        Logger.info(
          "[RockDoor] #{Map.get(player, :name)} opens Rock Door #{door} (switch #{switch})"
        )

        {[{:door, door, :open}, {:timer, {:close, door}, @open_ms, uses}],
         %{s | uses: Map.put(s.uses, door, uses)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use of a door's switches shuts it.
  @impl true
  def on_timer({:close, door}, uses, ctx) do
    if Map.get(Context.state(ctx).uses, door) == uses,
      do: [{:door, door, :close}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp nearest_door(ctx, at) do
    ctx
    |> Context.creatures(@door)
    |> Enum.map(&{Context.distance(&1.position, at), &1.guid})
    |> Enum.filter(fn {d, _} -> d <= @reach end)
    |> Enum.min_by(fn {d, _} -> d end, fn -> nil end)
    |> case do
      {_, guid} -> guid
      nil -> nil
    end
  end
end
