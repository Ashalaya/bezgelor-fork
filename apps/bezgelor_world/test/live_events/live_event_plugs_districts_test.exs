defmodule BezgelorWorld.LiveEvents.PlugsDistrictsTest do
  @moduledoc """
  The districts whose decoration ships (docs/design/live-events.md, "The city plugs"), as committed, one by one.

  A plug with flag 1 raises the ground under everybody's feet, by up to 19 m, and the server keeps the city's
  heights. So whoever stands on the city's ground there must not be left under it: a player who logged out, one
  who is there when the event begins, a unit. When the event ends the ground is gone again: whoever stands on it
  falls, and that must cost nothing.

  The places are walkable ones of the plain city under each district's raised ground, and of the decorated city
  over the plain one, read from the client's maps.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.LivePlugWire

  alias BezgelorCore.{Entity, Fall}
  alias BezgelorData.Store
  alias BezgelorWorld.{DesignedSpawns, Instances, LiveEvents}
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.Zone.{FallDamage, LiveEventPlugs}

  @event "winterfest"
  @deg0 {0.0, 0.0, 0.0}

  # The districts with their own ground (flag 1). `under`: places of the plain city under it, `{place, metres under it}`,
  # the deepest of each hill. `over`: places on it, `{place, metres over the plain city}`, the highest first.
  @raised %{
    2293 => %{
      under: [
        {{-3509.5, -885.0, -926.5}, 18.7},
        {{-3537.5, -879.19, -1050.5}, 13.0},
        {{-3408.5, -885.0, -919.5}, 7.1},
        {{-3467.5, -885.0, -1075.5}, 5.2},
        {{-3452.5, -885.0, -1028.5}, 5.2}
      ],
      over: [
        {{-3537.5, -867.99, -1060.5}, 13.4},
        {{-3511.5, -872.29, -917.5}, 12.7},
        {{-3526.5, -870.75, -1038.5}, 10.3},
        {{-3474.5, -874.85, -1069.5}, 10.1}
      ]
    }
  }

  # Units on a listed place of a district that is raised, each with its place to 0.1 m. The ground is the
  # city's at their feet; they stand among the plug's props, with flags 62 as with 63.
  @among_the_props %{
    2293 => [
      # An idle janitor behind the props.
      {53_871, {-3509.2, -885.0, -1005.1}},
      # Shade's Eve units at the mall's teleporters.
      {63_141, {-3494.7, -885.0, -988.2}},
      {63_439, {-3491.2, -885.0, -984.5}}
    ]
  }

  setup do
    quiet_events()
    :ok
  end

  defp read(name) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> name)
    |> File.read!()
    |> Jason.decode!()
  end

  defp rows do
    {by_event, []} = Plugs.parse(read("designed_live_event_plugs.json"))
    for {@event, worlds} <- by_event, {_world, rows} <- worlds, row <- rows, do: row
  end

  defp raised?(%{flags: flags}), do: rem(flags, 2) == 1
  defp raised_rows, do: Enum.filter(rows(), &raised?/1)

  defp row!(socket),
    do: Enum.find(rows(), &(&1.socket_id == socket)) || flunk("no row for #{socket}")

  defp saved(world, place), do: %{world_id: world, zone_id: 1, position: place, rotation: @deg0}
  defp login(saved), do: elem(Instances.login_spawn(%{id: 1, name: "One"}, saved), 0).position
  defp arrive(saved), do: elem(Instances.destination(%{}, saved), 1).position

  test "the districts that come with their own ground are the ones looked at here" do
    assert Enum.sort(for row <- raised_rows(), do: row.socket_id) == Enum.sort(Map.keys(@raised))
  end

  test "who logged out under the raised ground comes in at a free place while it is there, and at its own after" do
    for {socket, %{under: places}} <- @raised, {place, metres} <- places do
      %{world_id: world} = row!(socket)
      saved = saved(world, place)
      :ok = LiveEvents.override(@event, :on)
      free = login(saved)

      assert free != place,
             "#{socket}: a login at #{inspect(place)} comes in #{metres} m under the ground of the plug"

      assert arrive(saved) == free
      assert SafeSpots.find(LiveEvents.plugs(world), free) == nil

      :ok = LiveEvents.override(@event, :off)
      assert {login(saved), arrive(saved)} == {place, place}
    end
  end

  test "who logged out on the raised ground comes in where it stood, while the event is on and after it" do
    for {socket, %{over: places}} <- @raised, {place, _metres} <- places, mode <- [:on, :off] do
      :ok = LiveEvents.override(@event, mode)
      saved = saved(row!(socket).world_id, place)
      assert {login(saved), arrive(saved)} == {place, place}, "#{socket}, event #{mode}"
    end
  end

  test "who stands there when the event begins is taken off before the ground comes; who stands on it when it ends stays" do
    world = 980_000 + System.unique_integer([:positive])

    rows = for row <- raised_rows(), do: %{row | world_id: world}
    put_rows(%{@event => rows}, read("designed_live_event_safe_spots.json"))
    zone = start_zone(world_id: world)

    under = for {_s, %{under: places}} <- @raised, {place, _} <- places, do: place
    over = for {_s, %{over: places}} <- @raised, {place, _} <- places, do: place

    for {place, i} <- Enum.with_index(under ++ over),
        do: enter(zone, client(place), id: 7_800 + i, position: place)

    :ok = LiveEvents.override(@event, :on)

    for place <- under do
      assert_receive {:moved, ^place, %{world_id: ^world, world_change: true, position: free},
                      before},
                     3_000,
                     "#{inspect(place)} is left under the raised ground"

      assert free != place
      assert before == [], "#{inspect(place)}: the ground came before the move"
    end

    # The ones on top have the plugs, so their places were looked at too.
    for place <- over do
      assert_receive {:plugs, ^place, [_ | _]}, 3_000
      refute_received {:moved, ^place, _, _}
    end

    :ok = LiveEvents.override(@event, :off)

    for place <- over do
      assert_receive {:gone, ^place}, 3_000
      refute_received {:moved, ^place, _, _}
    end
  end

  # Somebody who comes back after the event, on foot or mounted, has no grace: only the height counts.
  test "the fall from the raised ground onto the city's takes no health of who logs in after the event" do
    for {socket, %{over: places}} <- @raised,
        {{x, y, z}, metres} <- places,
        info <- [%{}, %{mount: %{}}] do
      ground = y - metres

      assert fallen(state(info), {x, y, z}, ground) == 0,
             "#{socket}: #{metres} m from #{inspect({x, y, z})}"

      # The same fall from higher up does: it is found, and it is the height that makes it free.
      higher = ground + Fall.safe_drop() + 5.0

      assert fallen(state(info), {x, higher, z}, ground) in 1..999,
             "#{socket}: a longer fall there was not found"
    end
  end

  test "the ground goes from under a player with the event: that fall costs nothing, however deep, on foot or mounted" do
    world = 980_000 + System.unique_integer([:positive])
    area = {0, 0, 64, 64}

    [raised, flat] =
      for flags <- [63, 62],
          do: %{
            world_id: world,
            socket_id: 1976,
            plug_id: 3245,
            flags: flags,
            area: area,
            units: []
          }

    for info <- [%{}, %{mount: %{}}], {row, free?} <- [{raised, true}, {flat, false}] do
      put_rows(%{@event => [row]})
      :ok = LiveEvents.override(@event, :on)
      connection = spawn(fn -> Process.sleep(:infinity) end)

      held =
        info
        |> Map.merge(%{connection: connection, character: %{}})
        |> state(%{instance_id: 1, zone_id: world})
        |> LiveEventPlugs.sync()

      assert held.player_info[7].live_plugs == [row]

      # While the ground is there a fall costs what it costs.
      assert fallen(held, {1.0, 40.0, 1.0}, 0.0) > 0

      :ok = LiveEvents.override(@event, :off)
      without = LiveEventPlugs.sync(held)
      assert without.player_info[7].live_plugs == []
      taken = fallen(without, {1.0, 40.0, 1.0}, 0.0)
      if free?, do: assert(taken == 0, "the fall cost #{taken} of 1000"), else: assert(taken > 0)
    end
  end

  test "no unit of the city or of the event is left under the raised ground, and somebody can stand beside each" do
    :ok = LiveEvents.override(@event, :on)
    assert raised_rows() != []
    units = raised_rows() |> Enum.map(& &1.world_id) |> Enum.uniq() |> Map.new(&{&1, units(&1)})

    for %{world_id: world, socket_id: socket, area: {x0, z0, x1, z1}} = row <- raised_rows() do
      near =
        for {_id, {x, _, z}} = unit <- units[world], x >= x0, x < x1, z >= z0, z < z1, do: unit

      assert length(near) >= 20, "#{socket}: its units are not there"

      left =
        for {id, place} <- near, SafeSpots.find([row], place) != nil, do: {id, to_10cm(place)}

      assert Enum.sort(left) == Enum.sort(Map.get(@among_the_props, socket, [])), "#{socket}"

      # A player talks to a unit, uses or attacks it from within 5 m: two cells of 2 m.
      shut =
        for {id, {x, y, z} = place} <- near,
            {id, to_10cm(place)} not in left,
            Enum.all?(
              for(dx <- [-3, -1, 1, 3], dz <- [-3, -1, 1, 3], do: {x + dx, y, z + dz}),
              &SafeSpots.find([row], &1)
            ),
            do: {id, place}

      assert shut == [], "#{socket}: nobody can stand beside #{inspect(shut)}"
    end
  end

  defp to_10cm(place),
    do: place |> Tuple.to_list() |> Enum.map(&Float.round(&1 / 1, 1)) |> List.to_tuple()

  # The object spawns a zone puts up (`Zone.Creatures`): resources, collectables, mailboxes, bind points, portals.
  @objects [5, 8, 12, 14, 19]

  # Every unit of a world where its zone puts it: the captured ones with their moves, ours, and the event's.
  defp units(world) do
    {:ok, data} = Store.get_creature_spawns(world)
    captured = DesignedSpawns.apply_moves(data.creature_spawns, world)
    objects = for o <- Map.get(data, :object_spawns, []), o[:entity_type] in @objects, do: o
    event = LiveEvents.spawn_defs(world)
    assert captured != [] and event != []

    for unit <- captured ++ objects ++ DesignedSpawns.for_world(world) ++ event,
        do: {unit.creature_id, place(unit.position)}
  end

  defp place([x, y, z]), do: {x, y, z}
  defp place({_, _, _} = place), do: place

  # A zone with one player of 1,000 health, as far as the plugs and the falls read it.
  defp state(info, zone \\ %{zone_id: 22}) do
    player = %Entity{
      guid: 7,
      type: :player,
      position: {1.0, 40.0, 1.0},
      health: 1000,
      max_health: 1000
    }

    Map.merge(zone, %{entities: %{7 => player}, player_info: %{7 => info}})
  end

  # What a free fall from the place onto flat ground takes of the health: 10 m in the first second, a position
  # every 100 ms.
  defp fallen(state, {x, y, z}, ground) do
    now = System.monotonic_time(:millisecond)
    steps = Stream.map(0..1_000, &max(y - 0.1 * &1 * &1, ground))
    down = Enum.take_while(steps, &(&1 > ground)) ++ [ground]

    state =
      down
      |> Enum.with_index()
      |> Enum.reduce(state, fn {height, i}, state ->
        FallDamage.moved(state, 7, {x, height, z}, now + i * 100, fn _, _ -> ground end)
      end)

    1000 - state.entities[7].health
  end

  # A player's connection, named by the place it stands on: its move with the plugs it had been sent before, its
  # plugs, and their going.
  defp client(place) do
    test = self()

    connection(
      spawn_link(fn ->
        loop = fn loop, had ->
          receive do
            {:sent, op, data, _verdict} ->
              case plugs([{op, data}], for({:up, guid, _} <- had, do: guid)) do
                [{:up, _, _} = up] ->
                  send(test, {:plugs, place, [up]})
                  loop.(loop, [up | had])

                [{:down, _}] ->
                  send(test, {:gone, place})
                  loop.(loop, had)

                [] ->
                  loop.(loop, had)
              end

            {:teleport_to, location} ->
              send(test, {:moved, place, location, had})
              loop.(loop, had)

            _ ->
              loop.(loop, had)
          end
        end

        loop.(loop, [])
      end)
    )
  end
end
