defmodule BezgelorWorld.Scripts.RavingRavenok do
  @moduledoc """
  "Raving Ravenok" (Quest2 6597, Ellevar; GitHub #2260): "Catch Escaped Ravenok using Splorg Bait at
  Mistymurk Shore and return them to Dio at Mistymurk Camp" (QuestObjective 12876, 5 of them), the step
  retail's server script ran. Killing a ravenok does not do it.

  From the client tables:

    * **The bait**: Spell4 36683 "Throw Splorg Bait - Q6597 Obj0" (a 1 s cast, 30 m, at TargetGroup 4305 =
      the Escaped Ravenok 33483), whose one effect is a RavelSignal. It is the step's quest ability
      (`BezgelorWorld.Quest.ZoneAbilities`). The thrown bait is Creature2 32499 "Splorg Bait - Q6597 Obj0".
    * **The catch**: Spell4 37625 "Slowed - Q6597" ("You're slowed by the trailing Ravenok!"), a Snare that
      lasts until it is removed and stacks (Spell4StackGroup 286). The bait's cast prerequisite 12422 wants
      fewer than 5 stacks of it: a stack for each trailing ravenok, and at most 5 of them.
    * **The return**: WorldLocation2 25807, the place in the camp that the objective's text links.

  Designed (docs/design/designed-values.md, "Quest abilities"): a caught ravenok leaves the player's view
  and a copy for that player alone takes its place, eats the bait for `bait_ms/0` and then follows; within
  `return_reach/0` of the return place all that trail count at once and go. Leaving the world or the quest
  lets them go. The shore's own ravenok come back into view when their copies go.
  """
  use BezgelorWorld.Script, map: 22, objectives: [12_876]

  alias BezgelorWorld.Script.Context

  @quest 6597
  @index 0
  @objective 12_876
  @count 5
  @ravenok 33_483
  @bait 32_499
  @slowed 37_625
  @max_trailing 5
  # WorldLocation2 25807.
  @return_place {-2477.014, -763.774, -2944.055}

  # Designed: the 15 m a map marker counts from (`ObjectiveRules`), which takes in Dio, 8 m from the place.
  @return_reach 15.0
  @bait_ms 3_000

  # Designed: the trail. As a vanity pet follows (`BezgelorWorld.Zone.VanityPets`), one behind the other.
  @follow_ms 500
  @follow_distance 3.0
  @spacing 1.5
  @slack 2.0
  @speed 9.0

  @inert %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  @doc "How near the return place (metres) the trailing ravenok count."
  def return_reach, do: @return_reach

  @doc "How long a caught ravenok stays with the bait before it follows."
  def bait_ms, do: @bait_ms

  @impl true
  def on_load(_ctx), do: {[], %{}}

  # The bait landed at a ravenok: caught, unless five trail the player already.
  @impl true
  def on_signal(:baited, %{player: player, targets: targets}, ctx) do
    trailing = trailing(ctx, player)

    with true <- open?(ctx, player),
         true <- length(trailing) < @max_trailing,
         %{guid: unit, position: at, rotation: {yaw, _, _}} <- wild(ctx, player, targets) do
      actions = [
        # (a ravenok the player fought stops fighting)
        {:evade, unit},
        {:hide_from, player, unit},
        {:spawn, @bait, at, only_for: player, tag: {:bait, player, unit}},
        {:set_flags, {:spawned, {:bait, player, unit}}, @inert},
        {:spawn, @ravenok, at, only_for: player, tag: {:trailing, player, unit}, yaw: yaw},
        {:set_flags, {:spawned, {:trailing, player, unit}}, @inert},
        {:apply_aura, player, @slowed},
        {:timer, {:bait_eaten, player, unit}, @bait_ms},
        {:timer, {:follow, player}, @follow_ms}
      ]

      {actions, Map.put(state(ctx), player, trailing ++ [%{unit: unit, eating?: true}])}
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:bait_eaten, player, unit}, _data, ctx) do
    trailing =
      for caught <- trailing(ctx, player),
          do: if(caught.unit == unit, do: %{caught | eating?: false}, else: caught)

    {despawn(ctx, {:bait, player, unit}), put_trailing(ctx, player, trailing)}
  end

  def on_timer({:follow, player}, _data, ctx) do
    with [_ | _] = trailing <- trailing(ctx, player),
         %{position: position} <- Context.player(ctx, player) do
      if open?(ctx, player) and Context.distance(position, @return_place) <= @return_reach do
        {actions, state} = release(ctx, player)

        {actions ++
           [
             {:advance_objective, player, @objective, length(trailing)},
             {:log, :info,
              "[Script] Raving Ravenok: #{player} returned #{length(trailing)} ravenok"}
           ], state}
      else
        follow(ctx, player, position, trailing) ++ [{:timer, {:follow, player}, @follow_ms}]
      end
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The quest abandoned or done.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new != 1,
    do: release(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # The ravenok do not outlast a stay in the world: none trail a player who comes in, so nothing slows them.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if trailing(ctx, player) == [] and Context.has_aura?(ctx, player, @slowed),
      do: [{:remove_aura, player, @slowed}],
      else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: release(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp trailing(ctx, player), do: Map.get(state(ctx) || %{}, player, [])

  defp put_trailing(ctx, player, []), do: Map.delete(state(ctx) || %{}, player)
  defp put_trailing(ctx, player, trailing), do: Map.put(state(ctx) || %{}, player, trailing)

  # Is the catch open: the quest accepted and fewer than five returned?
  defp open?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == 1 and
      Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @index, @count) < @count
  end

  # The first living ravenok of the shore among the cast's units that does not trail the player yet.
  defp wild(ctx, player, targets) do
    Enum.find_value(targets, fn unit ->
      with %{creature_id: @ravenok, alive?: true} = creature <- Context.creature(ctx, unit),
           false <- Context.hidden_from?(ctx, player, unit) do
        creature
      else
        _ -> nil
      end
    end)
  end

  # Each runs up behind the player, the first caught nearest.
  defp follow(ctx, player, {px, py, pz} = position, trailing) do
    for {%{unit: unit, eating?: false}, place} <- Enum.with_index(trailing),
        [copy] <- [Context.spawned(ctx, {:trailing, player, unit})],
        %{position: {x, y, z} = at} <- [Context.creature(ctx, copy)],
        keep = @follow_distance + place * @spacing,
        distance = Context.distance(at, position),
        distance >= keep + @slack do
      k = keep / distance
      {:move_to, copy, {px + (x - px) * k, py + (y - py) * k, pz + (z - pz) * k}, @speed}
    end
  end

  # All that trail the player go, the shore's own come back into view, and nothing slows the player.
  defp release(ctx, player) do
    case trailing(ctx, player) do
      [] ->
        {[], state(ctx) || %{}}

      trailing ->
        actions =
          Enum.flat_map(trailing, fn %{unit: unit} ->
            despawn(ctx, {:bait, player, unit}) ++
              despawn(ctx, {:trailing, player, unit}) ++
              [{:show_to, player, unit}, {:cancel_timer, {:bait_eaten, player, unit}}]
          end)

        {actions ++ [{:remove_aura, player, @slowed}, {:cancel_timer, {:follow, player}}],
         put_trailing(ctx, player, [])}
    end
  end

  defp despawn(ctx, tag),
    do: if(Context.spawned(ctx, tag) == [], do: [], else: [{:despawn, {:spawned, tag}}])

  defmodule Bait do
    @moduledoc "Throw Splorg Bait, 36683, told to the quest's map script (`BezgelorWorld.Scripts.RavingRavenok`)."
    use BezgelorWorld.Script, spell: 36_683

    @impl true
    def on_cast(player, _spell4_id, targets, _ctx),
      do: [{:signal, :map, :baited, %{player: player, targets: targets}}]
  end
end
