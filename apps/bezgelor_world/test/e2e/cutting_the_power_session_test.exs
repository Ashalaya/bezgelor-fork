defmodule BezgelorWorld.E2E.CuttingThePowerSessionTest do
  @moduledoc """
  "Cutting the Power" (Exile 8042, Dominion 7898), Grimvault: "Corrupted Generators cannot be
  reached" (report 2023, issue 1261).

  Objective 14541 / 14482 "Blow up the Corrupted Generators" (ActivateTargetGroupChecklist, count 8)
  counts the Timed Explosives (39904); the hidden 14540 / 14039 counts the Timed Explosive Markers
  (39841). The capture has the eight Corrupted Generators (38488) of each installation, with checklist
  indices 0 to 7, on a platform 60 to 85 m above the terrain, and each objective's QuestDirection
  (392 Exile, 350 Dominion) points at them. A marker is shown while its bit in objective 0 is clear
  (prerequisite 15875); the explosive of a generator once the marker's bit is set and its own bit in
  objective 1 is clear (15881).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Accounts
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Creatures, Instance, VisibilityGates}

  @world 1061
  @quest 8042
  @generator 38_488
  @marker 39_841
  @explosive 39_904
  # The Exile installation's generator with checklist index 3, and QuestDirection 392's entry by it
  # (WorldLocation2 30209).
  @generator_index 3
  @entry {1268.954, -884.193, -984.147}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_cutting_the_power_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_cutting_the_power_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_cutting_the_power_listener)}
  end

  test "every Corrupted Generator has a marker and an explosive beside it, on its checklist index" do
    {:ok, defs, _} = Creatures.world_spawn_defs(@world)
    units = fn id -> for %{creature_id: ^id} = d <- defs, do: d end

    generators = units.(@generator)
    assert length(generators) == 16

    for id <- [@marker, @explosive], generator <- generators do
      beside =
        Enum.filter(units.(id), fn d ->
          d.quest_checklist_idx == generator.quest_checklist_idx and
            horizontal(d.position, generator.position) <= 8.0 and
            abs(y(d.position) - y(generator.position)) <= 2.0
        end)

      assert length(beside) == 1,
             "creature #{id}: #{length(beside)} units beside the generator at " <>
               "#{inspect(generator.position)} (index #{generator.quest_checklist_idx})"
    end

    # Nothing else of theirs stands in the world (the ring round marker 30188, under the terrain).
    assert length(units.(@marker)) == 16
    assert length(units.(@explosive)) == 16
  end

  test "a generator's marker shows until it is used, then its explosive until that is used" do
    zone = %{
      creatures: %{
        1 => unit(@marker, 3),
        2 => unit(@explosive, 3),
        3 => unit(@marker, 5),
        4 => unit(@explosive, 5)
      }
    }

    gates = VisibilityGates.checklist_index(zone)
    hidden = &VisibilityGates.checklist_hidden(zone, gates, &1)

    # Without the quest neither shows.
    assert hidden.(QuestLog.new()) == MapSet.new([1, 2, 3, 4])
    # Taken: the markers show, the explosives do not.
    assert hidden.(log([0, 0], %{})) == MapSet.new([2, 4])
    # Generator 3's marker used: its explosive shows in its place.
    assert hidden.(log([1, 0], %{0 => 8})) == MapSet.new([1, 4])
    # Its explosive used too: generator 3 shows neither, generator 5 its marker.
    assert hidden.(log([1, 1], %{0 => 8, 1 => 8})) == MapSet.new([1, 2, 4])
  end

  test "using the marker and then the explosive of one generator counts it once in each step",
       %{port: port} do
    {x, y, z} = @entry

    {account, character} =
      account_with_character(%{
        world_id: @world,
        world_zone_id: 2127,
        level: 50,
        location_x: x + 1.0,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [0, 0],
      reset: nil
    })

    client = log_in(port, account, character)
    zone = {@world, 1}
    creatures = Instance.creatures_in_range(zone, @entry, 30.0, true)

    find = fn id ->
      Enum.find(creatures, fn c ->
        c.entity.creature_id == id and c.spawn_def.quest_checklist_idx == @generator_index
      end)
    end

    assert %{entity: %{guid: marker}} = find.(@marker)
    assert %{entity: %{guid: explosive}} = find.(@explosive)

    client =
      TestClient.send_packet(client, :client_activate_unit_cast, Wire.activate_unit(1, marker))

    {client, _} = TestClient.expect(client, :server_quest_objective_update, 15_000)
    {client, after_marker} = TestClient.collect(client, 2_000)

    assert %{objectives: [1, 0], checklist: %{0 => 8}} =
             MemoryStore.dump(character.id).quests[@quest]

    assert Enum.any?(after_marker, &create?(&1, explosive))

    client =
      TestClient.send_packet(client, :client_activate_unit_cast, Wire.activate_unit(2, explosive))

    {client, _} = TestClient.expect(client, :server_quest_objective_update, 15_000)

    assert %{objectives: [1, 1], checklist: %{0 => 8, 1 => 8}} =
             MemoryStore.dump(character.id).quests[@quest]

    TestClient.close(client)
  end

  defp unit(creature_id, index),
    do: %{
      entity: %{creature_id: creature_id, position: {0.0, 0.0, 0.0}},
      spawn_def: %{quest_checklist_idx: index}
    }

  defp log(objectives, checklist) do
    QuestLog.new([
      %{
        id: @quest,
        state: QuestLog.state(:accepted),
        flags: 2,
        objectives: objectives,
        checklist: checklist,
        reset: nil
      }
    ])
  end

  defp horizontal(a, b) do
    {ax, _, az} = point(a)
    {bx, _, bz} = point(b)
    :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
  end

  defp y(p), do: elem(point(p), 1)

  defp point({_, _, _} = p), do: p
  defp point([px, py, pz]), do: {px, py, pz}

  defp create?({:server_entity_create, <<guid::little-32, _::binary>>}, guid), do: true
  defp create?(_packet, _guid), do: false

  defp log_in(port, account, character) do
    key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(key))

    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(account.id, key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.send_packet(:client_character_select, <<character.id::little-64>>)
      |> TestClient.expect(:server_player_create)
      |> elem(0)
      |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)

    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    client
  end
end
