defmodule BezgelorWorld.PublicEvent.VirtualItemGiftsTest do
  @moduledoc """
  The gifts of a public event's VirtualCollect objective when a player breaks many of its units before
  picking anything up, in a real zone instance. The row is the SuperMall's first Doorbuster store (event
  679, objective 4502): fifteen of virtual item 1180, one from each Doorbuster Present (68190).

    * Every unit broken leaves its own gift, also while earlier gifts of the same item still lie on the
      floor: a vacuum then takes them all (recordings of the station show about ten presents broken with
      area abilities and their gifts taken at once).
    * A quest unit's item is different: while the player has one waiting, no second one drops
      (`BezgelorWorld.Zone.VirtualItemLootTest`). That stays so.
    * Every unit of the objective's TargetGroup leaves a gift, unless a script marked it `no_gift`.
    * The pick-up that fills the count lets the zone's scripts act (spawn, kill) like any other credit.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.Instance

  @event 679
  @objective 4502
  @present 68_190
  @door 68_250
  @item 1180

  defmodule Store do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
      do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, level: 50, count: count}]

    def on_signal(:mark, creature_id, _ctx),
      do: [{:set_flags, {:creature_id, creature_id}, %{no_gift: true}}]

    def on_signal(_name, _data, _ctx), do: :ok

    # What a station's script does when a step is done: put a unit down and take the rest away.
    @impl true
    def on_public_event_objective(679, 4502, :succeeded, _count, _ctx),
      do: [{:spawn, 68_250, {12.0, 0.0, 0.0}, level: 50}, {:kill, {:creature_id, 68_190}}]

    def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok
  end

  defp definition do
    BezgelorWorld.PublicEvent.Definitions.parse(%{
      "events" => [
        %{
          "id" => @event,
          "start" => %{"kind" => "script"},
          "anchor" => [0.0, 0.0, 0.0],
          "radius" => 120
        }
      ]
    })
    |> Map.fetch!(@event)
  end

  setup do
    zone = start_zone(scripts: [{:map, :all, Store, nil}], public_events: [definition()])
    # (a character of the test's own: the kills' writes of the test before are not waited for)
    id = 976_900_000 + System.unique_integer([:positive])

    player =
      enter(zone, connection(), id: id, position: {0.0, 0.0, 0.0}, health: 100_000_000)

    assert :ok = activity(zone, {:start, @event, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert :ok = activity(zone, {:activate, @event, @objective})
    :ok = trigger(zone, "Store", :on_signal, [:spawn, {@present, {4.0, 0.0, 0.0}, 18}])
    assert length(alive(zone, @present)) == 18
    {:ok, zone: zone, player: player}
  end

  defp alive(zone, creature_id) do
    for c <- creatures_of(zone, creature_id, {0.0, 0.0, 0.0}),
        c.ai.state != :dead,
        do: c.entity.guid
  end

  defp break(zone, player, count) do
    for guid <- Enum.take(alive(zone, @present), count),
        do: damage(zone, guid, player, 100_000_000)
  end

  defp gifts(zone),
    do:
      for(
        %{drop: %{kind: :virtual, item_id: @item}} = d <- Instance.loot_list(pid(zone)).drops,
        do: d
      )

  defp pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  defp count(zone) do
    %{running: [e | _]} = activity(zone, :public_events)
    Map.get(e.objectives, @objective)
  end

  test "ten presents broken before anything is picked up give ten gifts, and one vacuum counts all ten",
       %{zone: zone, player: player} do
    break(zone, player, 10)

    assert length(gifts(zone)) == 10,
           "ten presents were broken and #{length(gifts(zone))} gifts lie on the floor"

    assert count(zone) == 0, "a broken present counted before its gift was taken"

    Instance.loot(zone, player, :vacuum)
    assert eventually(fn -> count(zone) == 10 end, 5_000) || flunk("the count is #{count(zone)}")
    assert gifts(zone) == []
    assert script_errors(zone) == []
  end

  test "a door a script marked no_gift leaves none; a present, and a door nobody marked, leave one each",
       %{zone: zone, player: player} do
    # (the store's TargetGroup lists the door beside the presents)
    door = fn x ->
      :ok = trigger(zone, "Store", :on_signal, [:spawn, {@door, {x, 0.0, 0.0}, 1}])
      [guid] = alive(zone, @door)
      guid
    end

    marked = door.(8.0)
    :ok = trigger(zone, "Store", :on_signal, [:mark, @door])
    damage(zone, marked, player, 100_000_000)
    assert gifts(zone) == [], "a unit marked no_gift left a gift"

    break(zone, player, 1)

    assert length(gifts(zone)) == 1,
           "a present beside a marked door left #{length(gifts(zone))} gifts"

    damage(zone, door.(10.0), player, 100_000_000)
    assert length(gifts(zone)) == 2, "a unit nobody marked no longer leaves its gift"
    assert script_errors(zone) == []
  end

  test "the pick-up that fills the count lets a script spawn and kill", %{
    zone: zone,
    player: player
  } do
    # (one at a time, so this holds whatever the number of gifts a player may have waiting)
    for _ <- 1..15 do
      break(zone, player, 1)
      Instance.loot(zone, player, :vacuum)
    end

    assert eventually(fn -> length(alive(zone, @door)) == 1 end, 3_000),
           "the script's unit did not come: #{inspect(script_errors(zone))}"

    assert eventually(fn -> alive(zone, @present) == [] end, 3_000),
           "#{length(alive(zone, @present))} presents are left"

    assert script_errors(zone) == []
  end
end
