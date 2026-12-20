defmodule BezgelorWorld.LiveEvents.WinterfestBogoTest.Relay do
  @moduledoc false
  # (a test's hand: `trigger(zone, "Relay", :on_signal, [action])` runs that public event action)
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, action, _ctx), do: [action]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestBogoTest do
  @moduledoc """
  BOGO ("Buy One, Get One") in a real zone instance (`BezgelorWorld.ScriptCase`): the boards
  store's station of the SuperMall's public event 679, world 3094.

  Retail: a board of face-down gifts; the player picks two, a matching pair counts, a mismatch hides
  them again. The station's goal is 10 pairs (4475), with two minutes beside it (4542) and its gather
  (4573) in front of the store.

  The gift kinds, their match spells and the mismatch spell are the client's; the pair rule is the
  store's own script (`BezgelorWorld.Scripts.Winterfest.Bogo`), and the board's ten pairs are the
  station's units are placed in the instance document (`instances/protostar-supermall.json`). What the client does not give is in
  `docs/design/designed-values.md`, "The Winterfest mall stations".
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.WinterfestStations

  @event 679
  @station 4475
  @timer 4542
  @mall 3094
  @grid 68_113
  @blue 68_133
  @red 68_184
  @match_green 80_217
  @match_blue 78_049
  @match_red 80_218
  @mismatch 78_050

  # The station's own lines of the run: the gather, then the pairs, with the two-minute goal beside
  # them and done with them.
  defp definition do
    [d] =
      Definitions.parse(%{
        "events" => [
          %{
            "id" => @event,
            "start" => %{"kind" => "script"},
            "anchor" => [612.011, -906.57, 187.936],
            "radius" => 60,
            "sequence" => [[@station]],
            "alongside" => %{"#{@station}" => [@timer]},
            "succeed_with" => %{"#{@station}" => [@timer]},
            "may_fail" => [@timer],
            "not_required" => [@timer]
          }
        ]
      })
      |> Map.values()

    d
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_501 + System.unique_integer([:positive]),
      public_events: [definition()],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.Bogo, nil},
        {:map, :all, BezgelorWorld.LiveEvents.WinterfestBogoTest.Relay, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp objective(zone, id) do
    public_events(zone)
    |> Map.get(@event, %{objective_states: []})
    |> Map.get(:objective_states, [])
    |> Enum.find(&(&1.id == id))
  end

  defp gifts(zone, creature_id) do
    {x, y, z} = WinterfestStations.center(:bogo)
    creatures_of(zone, creature_id, {x, y, z}, 60.0)
  end

  # The station opens (the gather before it is the run's own step; here the station is the step).
  defp open(zone) do
    assert :ok = activity(zone, {:start, @event, :gm})

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @station)) end, 4_000),
           "the station did not open: #{inspect(objective(zone, @station))}"

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @timer)) end, 4_000)
  end

  defp pick(zone, player, unit),
    do: Instance.activate_unit(zone, player, unit.entity.guid, :plain)

  test "the store places its board and ten pairs of the client's three gifts" do
    zone = zone()
    data = WinterfestStations.station(:bogo)

    # Ten pairs: four green, three blue, three red (the station's own designed board).
    assert data.pairs == %{green: 4, blue: 3, red: 3}
    assert Enum.sum(Map.values(data.pairs)) == 10
    assert length(gifts(zone, @grid)) == 8
    assert length(gifts(zone, @blue)) == 6
    assert length(gifts(zone, @red)) == 6
    # The board itself stands at the store.
    assert [_board] = creatures_of(zone, data.board, WinterfestStations.center(:bogo), 10.0)

    # Every unit the station relies on is a Creature2 row the client has.
    for id <- WinterfestStations.creature_ids(:bogo) do
      assert {:ok, _} = BezgelorData.get_creature(id),
             "Creature2 #{id} is not in the client's table"
    end
  end

  test "two gifts of a kind are a pair with the client's own match spell, a mismatch is not" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    [green1, green2 | _rest] = gifts(zone, @grid)
    [red | _] = gifts(zone, @red)

    # Two of a kind: the client's green match spell, and one pair of the ten.
    pick(zone, player, green1)
    pick(zone, player, green2)

    assert eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 3_000),
           "a matching pair did not count: #{inspect(objective(zone, @station))}"

    await_spell_start(@match_green, 2_000)

    # Two of different kinds: the mismatch spell, and the count stays.
    pick(zone, player, red)
    pick(zone, player, gifts(zone, @blue) |> hd())
    await_spell_start(@mismatch, 2_000)
    assert %{count: 1} = objective(zone, @station)

    # The same gift twice in a row is no pair at all: the first is still face down.
    [blue1, blue2 | _more] = gifts(zone, @blue)
    pick(zone, player, blue1)
    pick(zone, player, blue1)
    pick(zone, player, blue2)

    assert eventually(fn -> match?(%{count: 2}, objective(zone, @station)) end, 3_000)
    await_spell_start(@match_blue, 2_000)

    # And the third kind's own pair: the client's red match spell, the third pair.
    [red1, red2 | _reds] = gifts(zone, @red)
    pick(zone, player, red1)
    pick(zone, player, red2)

    assert eventually(fn -> match?(%{count: 3}, objective(zone, @station)) end, 3_000)
    await_spell_start(@match_red, 2_000)

    assert script_errors(zone) == []
  end

  test "ten pairs win the station, and its two-minute goal succeeds with it" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    # Four green pairs, then three blue, then three red: the board's own ten.
    for {id, pairs} <- [{@grid, 4}, {@blue, 3}, {@red, 3}], pair <- 1..pairs do
      units = gifts(zone, id)
      pick(zone, player, Enum.at(units, (pair - 1) * 2))
      pick(zone, player, Enum.at(units, (pair - 1) * 2 + 1))
    end

    assert eventually(fn -> match?(%{count: 10}, objective(zone, @station)) end, 5_000),
           "ten pairs did not count: #{inspect(objective(zone, @station))}"

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000),
           "the ten pairs did not win the station: #{inspect(objective(zone, @station))}"

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @timer)) end, 3_000),
           "succeed_with: the two-minute goal did not succeed with the station"

    assert script_errors(zone) == []
  end

  test "out of time: the two-minute goal fails, and the station ends so the run moves on" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    _player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    assert :ok = trigger(zone, "Relay", :on_signal, [:do, {:public_event, :fail, @event, @timer}])
    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @timer)) end, 3_000)

    # The pairs are not met, but the step's window has closed: the store's count is met for the run
    # (the time goal failing is what keeps the station from being won).
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 3_000),
           "the store waited on a window that closed: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end

  # The same run, with its gather first (4573, the client's step in front of the store): the goal is
  # not open until the gather is done, so a pair made before then must not open it.
  defp gathered_zone do
    [d] =
      Definitions.parse(%{
        "events" => [
          %{
            "id" => @event,
            "start" => %{"kind" => "script"},
            "anchor" => [612.011, -906.57, 187.936],
            "radius" => 60,
            "sequence" => [[4573], [@station]],
            "alongside" => %{"#{@station}" => [@timer]},
            "succeed_with" => %{"#{@station}" => [@timer]},
            "may_fail" => [@timer],
            "not_required" => [@timer]
          }
        ]
      })
      |> Map.values()

    start_zone(
      world_id: @mall,
      instance_id: 4_601 + System.unique_integer([:positive]),
      public_events: [d],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.Bogo, nil},
        {:map, :all, BezgelorWorld.LiveEvents.WinterfestBogoTest.Relay, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  test "a matched pair counts once: its two gifts are taken off the board for good" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    [green1, green2 | _rest] = gifts(zone, @grid)

    pick(zone, player, green1)
    pick(zone, player, green2)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 3_000)

    # The same two gifts again, A, B, A, B: they are matched, so they count nothing more.
    pick(zone, player, green1)
    pick(zone, player, green2)

    refute eventually(fn -> match?(%{count: 2}, objective(zone, @station)) end, 2_000),
           "a matched pair counted again: #{inspect(objective(zone, @station))}"

    assert %{count: 1} = objective(zone, @station)
    assert script_errors(zone) == []
  end

  test "a pair made before the goal is open does not open it: the run's own order holds" do
    zone = gathered_zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    assert :ok = activity(zone, {:start, @event, :gm})
    assert eventually(fn -> match?(%{status: :active}, objective(zone, 4573)) end, 4_000)

    [green1, green2 | _rest] = gifts(zone, @grid)
    pick(zone, player, green1)
    pick(zone, player, green2)

    refute eventually(fn -> match?(%{status: :active}, objective(zone, @station)) end, 2_000),
           "a pair opened 4475 before its gather was done: #{inspect(objective(zone, @station))}"

    refute match?(%{status: :active}, objective(zone, @station))

    assert script_errors(zone) == []
  end

  test "a member who joins the running board plays it, and one who leaves does not stop it" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    first = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    late = enter(zone, connection(), id: 7_703, position: {x, y, z}, health: 10_000_000)
    [green1, green2 | _rest] = gifts(zone, @grid)
    pick(zone, late, green1)
    pick(zone, late, green2)

    assert eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 3_000),
           "a member who joined the running board could not make a pair"

    # The first member leaves; the late member's next pair still counts.
    Instance.leave(zone, first)
    [blue1, blue2 | _] = gifts(zone, @blue)
    pick(zone, late, blue1)
    pick(zone, late, blue2)

    assert eventually(fn -> match?(%{count: 2}, objective(zone, @station)) end, 3_000),
           "a member's leaving stopped the board: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end

  test "a dead member cannot turn a gift over" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    Instance.death_admin(zone, player, :kill)
    [green1, green2 | _rest] = gifts(zone, @grid)
    pick(zone, player, green1)
    pick(zone, player, green2)

    refute eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 2_000),
           "a dead member made a pair: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end

  defp win(zone, player) do
    for {id, pairs} <- [{@grid, 4}, {@blue, 3}, {@red, 3}], pair <- 1..pairs do
      units = gifts(zone, id)
      pick(zone, player, Enum.at(units, (pair - 1) * 2))
      pick(zone, player, Enum.at(units, (pair - 1) * 2 + 1))
    end
  end

  test "the run's finish empties the store's pair state and closes the store, with no stop and no restart" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    [green1, green2 | _] = gifts(zone, @grid)
    pick(zone, player, green1)
    pick(zone, player, green2)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 3_000)

    assert :ok = trigger(zone, "Bogo", :on_public_event_finish, [@event, :success])

    state = script_state(zone, "Bogo")
    assert MapSet.size(state.matched) == 0,
           "the finish left #{MapSet.size(state.matched)} matched gift(s) in the store's state"

    refute state.open?, "the store still counts as open after the finish"
    assert script_errors(zone) == []
  end

  test "a second run in the same zone starts clean: the count is 0 again, the board's gifts stay, and a pair counts once" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)
    win(zone, player)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000)

    assert :ok = activity(zone, {:stop, @event, :success})
    assert :ok = trigger(zone, "Bogo", :on_public_event_finish, [@event, :success])

    open(zone)
    assert match?(%{count: 0}, objective(zone, @station)), "the second run began counted"
    assert length(gifts(zone, @grid)) == 8, "the board's green gifts did not stay on the board"

    [green1, green2 | _] = gifts(zone, @grid)
    pick(zone, player, green1)
    pick(zone, player, green2)

    assert eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 3_000),
           "a pair of the second run did not count: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end

  test "a member who dies during the station: the station stays open, and the dead member's turns count for nothing" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:bogo)
    player = enter(zone, connection(), position: {x, y, z}, health: 10_000_000)
    open(zone)

    [green1 | _] = gifts(zone, @grid)
    pick(zone, player, green1)

    Instance.death_admin(zone, player, :kill)
    assert match?(%{status: :active}, objective(zone, @station)), "a death ended the station"

    [_, green2 | _] = gifts(zone, @grid)
    pick(zone, player, green2)

    refute eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 2_000),
           "a dead member's turn made a pair"

    Instance.death_admin(zone, player, :revive)
    assert match?(%{status: :active}, objective(zone, @station))
    assert script_errors(zone) == []
  end
end
