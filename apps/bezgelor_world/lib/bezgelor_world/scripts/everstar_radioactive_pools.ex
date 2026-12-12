defmodule BezgelorWorld.Scripts.EverstarRadioactivePools do
  @moduledoc """
  The Radioactive Pools of the Everstar Grove (hazard 190, "Radioactive Pool"): a player who
  stands in the green radioactive waste round the Dawngrazer Rampage vista fills a radiation meter,
  which the client draws, and is poisoned harder at each threshold it reaches; out of the pools the
  meter empties. Nothing in the server did this: the pools hurt no one.

  Once a second (`pulse_ms/0`), each live player of the map in a pool (`BezgelorWorld.Hazard.Areas`)
  or with a meter is stepped (`BezgelorWorld.Hazard.step/4`):

    * the hazard appears and changes with ServerHazardList and ServerHazardAction (the list, then
      Enable, then TriggerHazardsUpdatedEvent; Remove when the meter is empty); the client
      refuses an action for a hazard it has no list entry for;
    * a threshold's poison (Radiation Poison T1-T3, 50276, 50298, 50299) is put on the player
      and taken off when the meter leaves it, for the status they see;
    * the poison's damage, a fraction of the maximum health, is dealt once a second.

  A player who dies loses the meter. Logs `[Hazard]`.
  """
  use BezgelorWorld.Script, map: [990]

  require Logger

  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Hazard.Areas
  alias BezgelorWorld.Script.Context

  @hazard 190
  @pulse_ms 1_000

  @doc "How often the meters are stepped (ms): one second of the meter's rate."
  def pulse_ms, do: @pulse_ms

  @impl true
  def on_load(_ctx), do: {[{:timer, :pulse, @pulse_ms}], %{meters: %{}}}

  @impl true
  def on_timer(:pulse, _data, ctx) do
    s = Context.state(ctx)

    case Hazard.entry(@hazard) do
      nil ->
        [{:timer, :pulse, @pulse_ms}]

      entry ->
        players = Map.new(Context.players(ctx), &{&1.guid, &1})

        # A player who left the map takes nothing with them: their client forgets the hazard.
        meters = Map.take(s.meters, Map.keys(players))

        {meters, actions} =
          Enum.reduce(players, {meters, []}, fn {guid, p}, {meters, acc} ->
            {meter, out} = player(entry, Map.get(meters, guid), p, ctx)
            meters = if meter, do: Map.put(meters, guid, meter), else: Map.delete(meters, guid)
            {meters, acc ++ out}
          end)

        {actions ++ [{:timer, :pulse, @pulse_ms}], %{s | meters: meters}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp player(entry, meter, %{alive?: false} = p, _ctx) do
    if meter,
      do:
        {nil,
         script_actions(entry, nil, [{:end_spell, Hazard.spell(entry, meter.tier)}, :remove], p)},
      else: {nil, []}
  end

  defp player(entry, meter, p, ctx) do
    exposed? = @hazard in Areas.at(ctx.world_id, p.position)
    {next, actions} = Hazard.step(entry, meter, exposed?)

    if :enable in actions, do: Logger.info("[Hazard] #{p.name} walks into a Radioactive Pool")

    {next, script_actions(entry, next, actions, p)}
  end

  defp script_actions(entry, meter, actions, p) do
    Enum.flat_map(actions, fn
      # The client's ServerHazardAction handler only finds a hazard its ServerHazardList handler has
      # added, and fails the message otherwise (a grey screen): the list goes first.
      :enable ->
        [{:packet, p.guid, list(entry, meter)}, action_packet(p, ServerHazardAction.enable())]

      :update ->
        [{:packet, p.guid, list(entry, meter)}, action_packet(p, ServerHazardAction.updated())]

      :remove ->
        [
          {:packet, p.guid, %ServerHazardList{hazards: []}},
          action_packet(p, ServerHazardAction.remove())
        ]

      {:start_spell, spell} ->
        [{:apply_aura, p.guid, spell}]

      {:end_spell, nil} ->
        []

      {:end_spell, spell} ->
        [{:remove_aura, p.guid, spell}]

      {:damage, fraction} ->
        case round((p.max_health || 0) * fraction) do
          n when n > 0 -> [{:hurt, p.guid, n, nil}]
          _ -> []
        end
    end)
  end

  defp action_packet(p, action),
    do: {:packet, p.guid, %ServerHazardAction{hazard_id: @hazard, action: action}}

  defp list(entry, meter) do
    %ServerHazardList{
      hazards: [
        ServerHazardList.hazard(
          hazard_id: @hazard,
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
