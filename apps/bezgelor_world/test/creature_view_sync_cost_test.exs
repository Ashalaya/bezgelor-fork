defmodule BezgelorWorld.CreatureViewSyncCostTest do
  @moduledoc """
  The view sync of a moving player (`BezgelorProtocol.CreatureView.maybe_sync/1`, about once a second each) asks the
  zone which creatures to create and which to destroy. The zone must not copy out the creatures the player already
  has, and what the player is sent, keeps and is registered for must be what asking for every creature within the
  forget range gave.
  """
  # Not async: uses the shared viewer registry and fixed world ids.
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorProtocol.{CreatureView, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityDestroy
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 910_117
  @centre {20_000.0, 0.0, 20_000.0}

  setup do
    {:ok, zone_pid} = InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Test"})

    on_exit(fn ->
      CreatureViewers.remove_all(self())
      InstanceSupervisor.stop_instance(@world, 1)
    end)

    {:ok, zone_pid: zone_pid}
  end

  # `n` creatures scattered up to 300 m from the centre: some dead (corpses), some despawned.
  defp populate(n, seed) do
    :rand.seed(:exsss, {seed, 3, 5})
    {cx, cy, cz} = @centre

    for i <- 1..n do
      angle = :rand.uniform() * 6.283
      far = :rand.uniform() * 300.0
      position = {cx + far * :math.cos(angle), cy, cz + far * :math.sin(angle)}
      {:ok, guid} = CreatureManager.spawn_creature(1, position, @world)

      case rem(i, 10) do
        0 ->
          :ok = Instance.update_creature({@world, 1}, guid, &%{&1 | ai: %{&1.ai | state: :dead}})

        1 ->
          :ok = Instance.update_creature({@world, 1}, guid, &Map.put(&1, :despawned, true))

        _ ->
          :ok
      end

      guid
    end
  end

  defp state(position, session) do
    %{
      session_data:
        Map.merge(
          %{
            world_id: @world,
            entity: %BezgelorCore.Entity{guid: 1, type: :player, position: position}
          },
          Map.put(session, :last_view_sync, nil)
        )
    }
  end

  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> [{opcode, data} | sent()]
    after
      0 -> []
    end
  end

  # The sync as it was: every creature within the forget range out of the zone, the difference worked out here.
  defp reference(position, known, hidden) do
    in_view =
      CreatureManager.get_creatures_in_range({@world, 1}, position, CreatureView.forget_range(),
        include_dead: true
      )

    near =
      for c <- in_view,
          distance(c.entity.position, position) <= CreatureView.view_range(),
          into: %{} do
        {c.entity.guid, c}
      end

    keep = MapSet.new(in_view, & &1.entity.guid)

    entering =
      Enum.reject(near, fn {g, _} -> MapSet.member?(known, g) or MapSet.member?(hidden, g) end)

    leaving = Enum.reject(known, &MapSet.member?(keep, &1))

    packets =
      Enum.flat_map(entering, fn {_, c} -> CreatureView.packets_for(c) end) ++
        Enum.map(leaving, fn guid ->
          {:ok, writer} =
            ServerEntityDestroy.write(%ServerEntityDestroy{guid: guid}, PacketWriter.new())

          {:server_entity_destroy, PacketWriter.to_binary(writer)}
        end)

    visible =
      known
      |> MapSet.difference(MapSet.new(leaving))
      |> MapSet.union(MapSet.new(entering, &elem(&1, 0)))

    {packets, visible, length(entering), length(leaving)}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  # A create carries the entity clock (`BezgelorCore.EntityClock`, a bit-packed uint32 after the guid and the
  # creature's header): the two ways are asked a few milliseconds apart, so its bytes are left out.
  defp without_clock(
         {:server_entity_create, <<head::binary-size(24), _clock::binary-size(5), rest::binary>>}
       ),
       do: {:server_entity_create, head, rest}

  defp without_clock(packet), do: packet

  # The words of every reply the zone sends while `fun` runs.
  defp reply_words(zone_pid, fun) do
    tracer = spawn_link(fn -> collect(0) end)
    :erlang.trace(zone_pid, true, [:send, {:tracer, tracer}])
    result = fun.()
    :erlang.trace(zone_pid, false, [:send])
    ref = :erlang.trace_delivered(zone_pid)

    receive do
      {:trace_delivered, ^zone_pid, ^ref} -> :ok
    end

    send(tracer, {:total, self()})

    receive do
      {:total, words} -> {words, result}
    end
  end

  defp collect(words) do
    receive do
      {:trace, _, :send, {tag, reply}, _to} when is_reference(tag) or is_list(tag) ->
        collect(words + :erts_debug.flat_size(reply))

      {:total, from} ->
        send(from, {:total, words})

      _ ->
        collect(words)
    end
  end

  test "a sync that brings nothing new copies no creature out of the zone", %{zone_pid: zone_pid} do
    populate(300, 1)
    {_packets, session} = CreatureView.enter_world(%{}, @world, @centre)
    assert MapSet.size(session.visible_creatures) > 80

    {words, after_sync} =
      reply_words(zone_pid, fn -> CreatureView.maybe_sync(state(@centre, session)) end)

    assert sent() == []
    assert after_sync.session_data.visible_creatures == session.visible_creatures
    assert words > 0, "no reply was traced"
    assert words < 500, "the zone replied with #{words} words for a sync that changed nothing"
  end

  test "the same packets, in the same order, the same view and viewers as asking for every creature" do
    guids = populate(300, 2)
    {cx, cy, cz} = @centre

    counts =
      for step <- 1..60 do
        :rand.seed(:exsss, {step, 9, 13})

        position =
          {cx + :rand.uniform() * 500.0 - 250.0, cy, cz + :rand.uniform() * 500.0 - 250.0}

        # (guids of units the zone no longer has among the known ones)
        known = MapSet.new(Enum.take_random(guids, :rand.uniform(200)) ++ [999_999_999])
        hidden = MapSet.new(Enum.take_random(guids, :rand.uniform(40)))
        CreatureViewers.remove_all(self())
        Enum.each(known, &CreatureViewers.add(&1, self()))

        {expected, visible, entered, left} = reference(position, known, hidden)

        new =
          CreatureView.maybe_sync(
            state(position, %{visible_creatures: known, hidden_creatures: hidden})
          )

        assert Enum.map(sent(), &without_clock/1) == Enum.map(expected, &without_clock/1)
        assert new.session_data.visible_creatures == visible
        assert new.session_data.hidden_creatures == hidden

        for guid <- guids,
            do: assert(self() in CreatureViewers.viewers(guid) == MapSet.member?(visible, guid))

        {entered, left}
      end

    assert Enum.sum(Enum.map(counts, &elem(&1, 0))) > 500
    assert Enum.sum(Enum.map(counts, &elem(&1, 1))) > 500
  end

  test "a zone that is not running takes every known creature out of view, as before" do
    known = MapSet.new([11, 12])
    new = CreatureView.maybe_sync(state(@centre, %{instance_id: 77, visible_creatures: known}))

    assert [{:server_entity_destroy, _}, {:server_entity_destroy, _}] = sent()
    assert new.session_data.visible_creatures == MapSet.new()
  end
end
