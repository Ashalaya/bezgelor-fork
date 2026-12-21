defmodule BezgelorWorld.PublicEvent.EventJoinTest do
  @moduledoc """
  What a player is told on joining an open-world public event (`ServerPublicEventStart`), for every event that
  starts by itself and for Pikefall Expedition (49) in particular.

  Pikefall's join crashed the game client 2 to 45 seconds after it. Its packets were well formed (the client's own
  parser takes them), but one of its objectives, 59, is of type 28 (a VirtualItemDeposit): a type the client's
  objective enum lacks, and at the time this server had no rule for it, so the event could never advance it. No
  other event that starts by itself sent such an objective. The tests hold the line: a join names only objectives
  of the event, of a type the server runs, in the event's world. Type 28 has a rule now (`BezgelorWorld.PublicEvent`,
  virtual items), and Pikefall's definition still omits 59.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @pikefall 49
  @supply_depots 59
  @auto_start [:proximity, :timer, :zone]

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 5}

  defp auto_start_events do
    for {id, d} <- Definitions.all(),
        d.start.kind in @auto_start,
        template = Data.template(id),
        do: {id, d, template}
  end

  # The ServerPublicEventStart a member of `team` gets when it joins the running event.
  defp join_packet(template, definition, team) do
    {e, _} = PublicEvent.new(template, definition, 1_000)
    PublicEvent.start_packet(e, team, 2_000)
  end

  defp join_packets(template, definition) do
    for team <- template.teams, do: {team, join_packet(template, definition, team)}
  end

  test "there are events that start by themselves to hold to this" do
    assert length(auto_start_events()) >= 20
  end

  test "a join names only objectives of the event, of a type the server runs" do
    for {id, d, t} <- auto_start_events(),
        {team, packet} <- join_packets(t, d),
        o <- packet.objectives do
      objective = Enum.find(t.objectives, &(&1.id == o.id))
      assert objective, "event #{id}, team #{team}: objective #{o.id} is not the event's"

      refute objective.type == :unknown,
             "event #{id}, team #{team}: objective #{o.id} is of type #{objective.type_id}, which this server cannot run; " <>
               "leave it out of the event (definition `omit`)"
    end
  end

  test "a join names the event's own place and its objectives' places, in the event's world" do
    for {id, d, t} <- auto_start_events(), {team, packet} <- join_packets(t, d) do
      places = packet.locations ++ Enum.flat_map(packet.objectives, & &1.locations)

      for location <- places do
        assert {:ok, %{worldId: world}} = BezgelorData.get_world_location(location),
               "event #{id}, team #{team}: WorldLocation2 #{location} does not exist"

        assert world == t.world_id,
               "event #{id}, team #{team}: WorldLocation2 #{location} is in world #{world}, the event in #{t.world_id}"
      end
    end
  end

  test "a join is for a team the event has and sends each objective once" do
    for {id, d, t} <- auto_start_events(), {team, packet} <- join_packets(t, d) do
      assert packet.team in t.teams, "event #{id}: team #{packet.team}"
      ids = Enum.map(packet.objectives, & &1.id)
      assert ids == Enum.uniq(ids), "event #{id}, team #{team}: an objective twice"
    end
  end

  describe "Pikefall Expedition (49)" do
    setup do
      definition = Definitions.get(@pikefall)
      {:ok, definition: definition, template: Data.template(@pikefall)}
    end

    test "the supply depots (59, type 28) are not part of the event", %{
      definition: d,
      template: t
    } do
      # The client table has the objective and the server has a rule for its type (28,
      # VirtualItemDeposit); Pikefall's definition still leaves it out, so it is not run.
      assert Enum.any?(
               t.objectives,
               &(&1.id == @supply_depots and &1.type == :virtual_item_deposit)
             )

      assert @supply_depots in d.omit

      {e, out} = PublicEvent.new(t, d, 1_000)
      refute Map.has_key?(e.objectives, @supply_depots)
      refute Enum.any?(out, &match?({:transition, {:objective, @supply_depots, _, _}}, &1))
    end

    test "the join names the four objectives the server runs, in the event's team", %{
      definition: d,
      template: t
    } do
      {e, _} = PublicEvent.new(t, d, 1_000)

      {_e, [{:send, guid, %World.ServerPublicEventStart{} = start} | _units]} =
        PublicEvent.join(e, @player, 2_000)

      assert guid == @player.guid
      assert start.event_id == @pikefall
      assert start.team == 3
      assert Enum.map(start.objectives, & &1.id) == [60, 61, 214, 218]

      status = Map.new(start.objectives, &{&1.id, &1.status.status})
      assert status == %{60 => :active, 61 => :inactive, 214 => :active, 218 => :active}
    end

    test "the event still plays to its end without the depots", %{definition: d, template: t} do
      {e, _} = PublicEvent.new(t, d, 1_000)
      {e, _} = PublicEvent.join(e, @player, 2_000)

      {e, _} =
        Enum.reduce(1..10, {e, []}, fn n, {e, _} ->
          PublicEvent.unit_killed(e, 100 + n, 21_809, [], @player.guid, 3_000)
        end)

      {e, _} =
        Enum.reduce(1..15, {e, []}, fn n, {e, _} ->
          PublicEvent.unit_killed(e, 200 + n, 22_287, [], @player.guid, 4_000)
        end)

      assert e.objectives[60].status == :succeeded
      assert e.objectives[218].status == :succeeded
      assert e.objectives[61].status == :active

      # (the Stalagmight, a static spawn the zone registers as the objective's unit)
      {e, _} =
        PublicEvent.add_unit(e, 300, 61, %{creature_id: 18_628, health: 9_000, max_health: 9_000})

      {e, out} = PublicEvent.unit_killed(e, 300, 18_628, [], @player.guid, 5_000)
      assert e.objectives[61].status == :succeeded
      assert {:finished, :success} in for({:transition, t} <- out, do: t)
      assert e.status == :success
    end
  end

  # The client's own parser takes every join packet (needs a copy of the client, see AGENTS.md).
  @tag :client_oracle
  test "the client's parser takes every join" do
    for {id, d, t} <-
          auto_start_events() ++
            [{@pikefall, Definitions.get(@pikefall), Data.template(@pikefall)}],
        {team, packet} <- join_packets(t, d) do
      payload = ClientOracle.encode(World.ServerPublicEventStart, packet)

      assert :ok = ClientOracle.accepts?(World.ServerPublicEventStart.opcode(), payload),
             "event #{id}, team #{team}: the client refuses the join"
    end
  end
end
