defmodule BezgelorWorld.Scripts.Winterfest.ChainStore do
  @moduledoc """
  CHAIN STORE, the SuperMall's public event 679 (Winterfest, world 3094): a room of swinging
  chains and patrolling chain bots, fourteen trinkets to collect (objective 4479, count 14), a
  three-minute goal beside it (4539) and an optional lose rule (4540, "Don't get hit by a Chain
  Anchor or a Protostar Chainbot"), whose points a catch costs.

  The client's rows give the store: the trinkets (Creature2 68214, the Chain Store Tchotchke, whose
  collect spell is 83653), the Chain Anchor (68245) and the Protostar Chainbot (68150) with their
  Chained spells (77322 orange, 77324 bot). The run's instance document places the 14 trinkets, the
  3 anchors and the 2 bots (`instances/protostar-supermall.json`) on the friendly faction (219).

  What the client does not say, and what is designed here (`docs/design/designed-values.md`,
  "The Winterfest Chain Store"):

    * a trinket counts when a member uses its collect cast (the definition's credit, once per
      member); a plain use counts nothing, and the script never advances the store itself;
    * while 4479 is open, every `@period_ms` (2 s) the chains sweep: a live member within
      `@reach` (3.5 m) of an anchor or a bot is caught, and the Chained spell of the unit that
      caught them plays. A member is caught once;
    * a catch fails the lose rule (4540) once, and nothing else: the goal and the store go on;
    * the chain bots walk an 8 m square round their posts while the store is open; when the store
      ends, each stands where it is on a one-point patrol (a stop would halt only the leg under way);
    * when the three-minute goal (4539) runs out while the store is open, the store's count is met
      for the run, so the run moves on, and the store is not won (the run's time goal).
  """

  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context

  @event 679
  @station 4479
  @timer 4539
  @lose_rule 4540
  @sweep :chain_sweep
  @anchor 68_245
  @chainbot 68_150
  @chain_anchor_spell 77_322
  @chainbot_spell 77_324
  @period_ms 2_000
  @reach 3.5
  # A chain bot's round about its post: 8 m square, 2.5 m/s (designed; a shopper walks faster).
  @round_radius 8.0
  @round_speed 2.5

  @initial %{open?: false, walked?: false, caught?: false, caught: MapSet.new(), sweeps: 0}

  @impl true
  def on_load(_ctx), do: {[], @initial}

  # The store opened: the chains start sweeping and the bots walk their rounds, once per run.
  @impl true
  def on_public_event_objective(@event, @station, :active, _count, ctx) do
    state = %{current(ctx) | open?: true}

    if state.walked? do
      {[], state}
    else
      {[{:timer, @sweep, @period_ms} | rounds(ctx)], %{state | walked?: true}}
    end
  end

  # The store is done (collected, or its step ended): the sweep stops and the bots stand down.
  def on_public_event_objective(@event, @station, status, _count, ctx)
      when status in [:succeeded, :failed] do
    {[{:cancel_timer, @sweep} | stand_down(ctx)], %{current(ctx) | open?: false}}
  end

  # The lose rule failed on a catch: the store's goal stays open.
  def on_public_event_objective(@event, @lose_rule, :failed, _count, ctx),
    do: {[], %{current(ctx) | caught?: true}}

  # The three-minute goal ran out while the store is open: the store's count is met for the run,
  # so the run moves on; the store is not won (its time goal failed, see the run's `time_goals`).
  def on_public_event_objective(@event, @timer, :failed, _count, ctx) do
    state = current(ctx)

    if state.open?,
      do: {[{:public_event, :succeed, @event, @station}], state},
      else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_timer(@sweep, _data, ctx) do
    state = current(ctx)

    if state.open? do
      reached = chains(ctx)

      fresh =
        for player <- Context.players(ctx),
            player.alive?,
            not MapSet.member?(state.caught, player.guid),
            hit = hit_by(player.position, reached),
            hit != nil,
            do: {player.guid, hit.creature_id}

      fail =
        if fresh != [] and not state.caught?,
          do: [{:public_event, :fail, @event, @lose_rule}],
          else: []

      caught = Enum.reduce(fresh, state.caught, fn {guid, _}, acc -> MapSet.put(acc, guid) end)

      {fail ++ Enum.map(fresh, &chained/1) ++ [{:timer, @sweep, @period_ms}],
       %{state | caught: caught, caught?: state.caught? or fresh != [], sweeps: state.sweeps + 1}}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The run ended (or was stopped): the sweep stops, the bots stand down, and the next run starts
  # with a clean store.
  @impl true
  def on_public_event_finish(@event, _result, ctx),
    do: {[{:cancel_timer, @sweep} | stand_down(ctx)], @initial}

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp current(ctx), do: Context.state(ctx) || @initial

  # The units that sweep the room, where they stand now.
  defp chains(ctx) do
    for id <- [@anchor, @chainbot], unit <- Context.creatures(ctx, id), do: unit
  end

  # The chain bots walk a square round their posts while the store is open.
  defp rounds(ctx) do
    for unit <- chains(ctx),
        unit.creature_id == @chainbot,
        do: {:patrol, unit.guid, square(unit.position, @round_radius), [speed: @round_speed]}
  end

  # A bot's round is over: a one-point patrol at its own place. A `{:stop, ...}` would halt only the
  # leg under way, and the AI would walk the square on at its next idle tick (see AutoMania).
  defp stand_down(ctx) do
    for unit <- chains(ctx),
        unit.creature_id == @chainbot,
        do: {:patrol, unit.guid, [unit.position], [speed: @round_speed]}
  end

  defp square({x, y, z}, r),
    do: [{x + r, y, z}, {x, y, z + r}, {x - r, y, z}, {x, y, z - r}]

  # The first chain that reaches `position`, or nil.
  defp hit_by(position, reached),
    do: Enum.find(reached, fn unit -> distance(position, unit.position) <= @reach end)

  # The caught member carries the Chained spell of what caught them.
  defp chained({guid, @chainbot}), do: {:apply_aura, guid, @chainbot_spell}
  defp chained({guid, _anchor}), do: {:apply_aura, guid, @chain_anchor_spell}

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end
end
