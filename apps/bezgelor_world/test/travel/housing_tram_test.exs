defmodule BezgelorWorld.Travel.HousingTramTest do
  @moduledoc """
  "Housing of the Future" (9160 in Thayd, 9159 in Illium): "Take a Protostar Tram to the Housing of the
  Future exhibit" (QuestObjective 17643, 17644). Reports: the tram went from view as soon as it was used
  and the player stayed where they stood, with the step counted.

  The trams players use (Creature2 54143, 54179, 54192 and 54193 in Thayd, 54251, 54252 and 54254 in
  Illium: "Housing Taxi - Thayd - HOTF - Galeras Entrance") are plain units with an activate spell
  (Spell4 60912) and no UnitVehicle. Each has a Taxi of its own, the same name, model and display, that a
  script spawned (56215 "Housing Taxi Spawned - Thayd - HOTF - Galeras Entrance", UnitVehicle 514), and
  seven client splines that nothing else uses, 20325, 20328, 20330 and 20337 to 20340, start within 6 m
  of the seven trams and end at the exhibits' doors. Their nodes carry the ride's own times.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  # {world, quest, tram, its position, its Taxi, its UnitVehicle, the Spline2, the ride's seconds (the
  # frameTime between its first and last travelled nodes)}
  @trams [
    {51, 9160, 54_143, {4259.935, -810.8062, -2170.516}, 56_215, 514, 20_339, 23.0},
    {51, 9160, 54_179, {3878.451, -776.2112, -2347.449}, 56_232, 516, 20_338, 25.6},
    {51, 9160, 54_192, {3874.892, -858.5887, -1594.648}, 56_233, 518, 20_340, 9.3},
    {51, 9160, 54_193, {3497.327, -842.2952, -1965.028}, 56_234, 519, 20_337, 20.2},
    {22, 9159, 54_251, {-3780.718, -865.0889, -679.5779}, 56_239, 520, 20_325, 18.3},
    {22, 9159, 54_252, {-2873.044, -905.2151, -439.0173}, 56_240, 522, 20_330, 26.2},
    {22, 9159, 54_254, {-2974.513, -897.4826, -1283.551}, 56_241, 521, 20_328, 27.9}
  ]

  # The quests' receivers (WorldLocation2 42820 and 42821), at the exhibits' doors.
  @doors %{51 => {4047.05, -1697.25}, 22 => {-3265.52, -824.68}}
  @factions %{51 => 167, 22 => 166}

  for {world, quest, tram, at, taxi, vehicle, spline, seconds} <- @trams do
    test "tram #{tram} in world #{world} carries its rider to the exhibit" do
      tram = {unquote(tram), unquote(Macro.escape(at))}
      {id, flight} = ride(unquote(world), unquote(quest), tram, [1, 0, 0, 0])

      assert %{
               splines: [%{spline_id: unquote(spline), cycle_ms: cycle_ms}],
               origin: %{position: unquote(Macro.escape(at))},
               destination: %{world_id: unquote(world), position: {x, _, z}},
               vehicle: %{
                 creature_id: unquote(taxi),
                 vehicle_id: unquote(vehicle),
                 kind: :quest_vehicle
               }
             } = flight

      # The ride takes the time its nodes say.
      assert_in_delta cycle_ms / 1000, unquote(seconds), 0.3

      {door_x, door_z} = @doors[unquote(world)]
      assert :math.sqrt((x - door_x) ** 2 + (z - door_z) ** 2) < 35.0

      assert objectives(id, unquote(quest)) == [1, 1, 0, 0]
    end
  end

  test "the end of the ride does no other step of the quest" do
    for {_, _, _, _, taxi, _, _, _} <- @trams,
        do: assert(BezgelorWorld.Escorts.rides(taxi) == [])

    # "Activate the Housing Model Hologram" stays the hologram's, which stands at the door.
    for objective <- [18_081, 18_082],
        do: refute(BezgelorWorld.Escorts.on_arrival?(objective))
  end

  # The boarding step (17643, 17644) does not wait for the first: both are Optional (flag 0x20) and
  # neither is Sequential (0x2), which only the last two steps (17920 and 17921, 18081 and 18082)
  # carry (QuestObjective flags 160, 48, 1154, 3). A player who goes straight to a tram rides it.
  test "a tram gives its ride before the first step is done" do
    {51, quest, tram, at, _, _, _, _} = hd(@trams)
    {id, zone, guid, unit} = beside(51, quest, {tram, at}, [0, 0, 0, 0])

    assert use_tram(zone, guid, unit) == :answered
    assert_receive {:connection_message, {:vehicle_route, _}}, 5_000
    assert eventually(fn -> objectives(id, quest) == [0, 1, 0, 0] end, 4_000)
  end

  defp ride(world, quest, tram, progress) do
    {id, zone, guid, unit} = beside(world, quest, tram, progress)

    # The step counts, as the reports had it, and the ride starts.
    assert use_tram(zone, guid, unit) == :answered
    assert eventually(fn -> objectives(id, quest) == [1, 1, 0, 0] end, 4_000)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 5_000
    {id, flight}
  end

  # The player presses the tram and says yes: its activate spell (castMethod 5, ClientSideInteraction
  # 1028) opens the client's window, whose answers are 3 (started) and 1 (succeeded).
  defp use_tram(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 7)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
        :answered
    after
      2_000 -> :no_window
    end
  end

  defp beside(world, quest, {tram, {x, y, z} = at}, progress) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: progress, reset: nil})
    zone = start_zone(world_id: world, instance_id: 850_000 + System.unique_integer([:positive]))
    near = {x + 1.5, y, z}

    guid =
      enter(zone, connection(),
        id: id,
        position: near,
        character: [level: 15, faction_id: @factions[world]],
        health: 1_000
      )

    [%{entity: %{guid: unit}}] = creatures_of(zone, tram, at, 1.0)
    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
    _ = collect_packets(300)
    {id, zone, guid, unit}
  end

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]
end
