defmodule BezgelorWorld.Zone.MoveWithoutUnitTest do
  @moduledoc """
  A movement packet tells the player's caster that it moved (`Spell.Caster.moved/3`), which reads the
  caster alone: the zone must not build the player's spell unit (its properties, auras, reputation and
  achievement reads) for it, up to about 120 times a second in a busy zone.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  import BezgelorWorld.Test.CallCount

  @character_id 4611
  @pos {100.0, 0.0, 100.0}

  # The state of a running zone with one player in it, taken out of the process so the test can hand it
  # the message itself (and nothing else, a tick say, is counted).
  defp zone_state do
    world_id = 964_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    guid = EntityId.player(@character_id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Tester",
      level: 16,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 900,
      max_health: 900
    }

    character = %BezgelorDb.Schema.Character{
      id: @character_id,
      name: "Tester",
      class: 3,
      race: 1,
      level: 16,
      total_xp: 40_000,
      faction_id: 167
    }

    connection = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter({world_id, 1}, player, character, connection)
    state = :sys.get_state(Instance.via_tuple(world_id, 1))
    InstanceSupervisor.stop_instance(world_id, 1)
    {state, guid}
  end

  test "a movement packet builds no spell unit, and still moves the player" do
    {state, guid} = zone_state()
    to = {101.0, 0.0, 100.0}

    {{:noreply, moved}, built} =
      calls({Unit, :from_player, 6}, fn ->
        Instance.handle_cast({:player_moved, guid, to, nil}, state)
      end)

    assert moved.entities[guid].position == to
    assert built == 0
  end
end
