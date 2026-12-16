defmodule BezgelorWorld.Scripts.ProximityHazards do
  @moduledoc """
  The meters of the proximity hazards (`BezgelorWorld.Hazard.Proximity`): Wigwalli Treasure's
  "Wigwalli Treasure Proximity" (Hazard 116) and its dig bar. Nothing in the server showed them, so
  a player on the quest had no meter and no "Dig for Treasure!" button.

  Once a second (`pulse_ms/0`), each live player of the map whose quest step is open is measured
  against the nearest live unit of the step's target creature, and their meter is stepped
  (`BezgelorWorld.Hazard.Proximity.step/3`):

    * the hazard appears and changes with ServerHazardList and ServerHazardAction (the list, then
      Enable, then TriggerHazardsUpdatedEvent; Remove when it goes); the client refuses an action
      for a hazard it has no list entry for;
    * the threshold's spell (Spell4 44477, the dig bar) is put on the player and taken off when the
      meter leaves it, the step is done or the player dies.

  Logs `[Hazard]`.
  """
  use BezgelorWorld.Script, map: BezgelorWorld.Hazard.Proximity.worlds()

  require Logger

  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Hazard.Proximity
  alias BezgelorWorld.Script.Context

  @pulse_ms 1_000

  @doc "How often the meters are stepped (ms)."
  def pulse_ms, do: @pulse_ms

  @impl true
  def on_load(_ctx), do: {[{:timer, :pulse, @pulse_ms}], %{meters: %{}}}

  @impl true
  def on_timer(:pulse, _data, ctx) do
    s = Context.state(ctx)
    players = Map.new(Context.players(ctx), &{&1.guid, &1})

    # Meters are kept per {player, hazard}; a player who left the map takes nothing with them.
    meters = Map.filter(s.meters, fn {{guid, _hazard}, _} -> Map.has_key?(players, guid) end)

    {meters, actions} =
      ctx.world_id
      |> Proximity.in_world()
      |> Enum.reduce({meters, []}, fn hazard, acc -> hazard(hazard, players, ctx, acc) end)

    {actions ++ [{:timer, :pulse, @pulse_ms}], %{s | meters: meters}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp hazard(hazard, players, ctx, {meters, acc}) do
    case Hazard.entry(hazard.hazard) do
      nil ->
        {meters, acc}

      entry ->
        open =
          for {guid, p} <- players,
              p.alive?,
              Proximity.step_open?(hazard, Context.quest_log(ctx, guid)),
              into: %{},
              do: {guid, p}

        # The targets are looked up only when a player needs them (a world has many creatures).
        targets =
          if map_size(open) > 0,
            do: for(c <- Context.creatures(ctx, hazard.unit), do: c.position),
            else: []

        Enum.reduce(players, {meters, acc}, fn {guid, p}, {meters, acc} ->
          key = {guid, hazard.hazard}
          meter = Map.get(meters, key)
          distance = if Map.has_key?(open, guid), do: Proximity.nearest(targets, p.position)

          if meter == nil and distance == nil do
            {meters, acc}
          else
            {next, out} = Proximity.step(entry, meter, distance)

            if :enable in out,
              do: Logger.info("[Hazard] #{p.name} is near a target of hazard #{hazard.hazard}")

            meters = if next, do: Map.put(meters, key, next), else: Map.delete(meters, key)
            {meters, acc ++ script_actions(entry, next, out, p)}
          end
        end)
    end
  end

  defp script_actions(entry, meter, actions, p) do
    Enum.flat_map(actions, fn
      # The client's ServerHazardAction handler only finds a hazard its ServerHazardList handler has
      # added, and fails the message otherwise (a grey screen): the list goes first.
      :enable ->
        [
          {:packet, p.guid, list(entry, meter)},
          action_packet(entry, p, ServerHazardAction.enable())
        ]

      :update ->
        [
          {:packet, p.guid, list(entry, meter)},
          action_packet(entry, p, ServerHazardAction.updated())
        ]

      :remove ->
        [
          {:packet, p.guid, %ServerHazardList{hazards: []}},
          action_packet(entry, p, ServerHazardAction.remove())
        ]

      {:start_spell, spell} ->
        [{:apply_aura, p.guid, spell}]

      {:end_spell, spell} ->
        [{:remove_aura, p.guid, spell}]
    end)
  end

  defp action_packet(entry, p, action),
    do: {:packet, p.guid, %ServerHazardAction{hazard_id: entry.id, action: action}}

  defp list(entry, meter) do
    %ServerHazardList{
      hazards: [
        ServerHazardList.hazard(
          hazard_id: entry.id,
          type: entry.hazardTypeEnum,
          meter: meter.value,
          max: entry.meterMaxValue,
          current_threshold: meter.tier,
          proc_spell4_id: Hazard.spell(entry, meter.tier) || 0
        )
      ]
    }
  end
end
