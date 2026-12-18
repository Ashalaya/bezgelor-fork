defmodule BezgelorWorld.Housing.HouseFallTest do
  @moduledoc """
  The safety net of a residence (#1828): a player who falls below every house is put back on the ground, at
  the house's door, instead of falling until they leave.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Housing.Commands
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @house 1229
  @outside {1487.9, -711.7, 1440.8}
  @inside {1482.4, -811.4, 1444.5}

  setup do
    {account, character} =
      account_with_character(%{faction_id: 166, level: 14, world_id: @open, world_zone_id: 0})

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    state = enter_world(state)
    %{id: rid} = Housing.residence_of(character.id)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: 293, build_state: 4})
    {_, state} = Commands.run(["home"], state)
    {:ok, state: enter_world(state), rid: rid}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    state
  end

  defp report_doors(state, rid) do
    for {x, y, z} <- [@outside, @inside] do
      Housing.zone_request(
        state.session_data,
        {:place_decor,
         %{
           residence: {1, rid},
           decor_id: 1,
           decor_info_id: 633,
           operation: 0,
           floats: [x, y, z, 0.0, 0.7071067, 0.0, 0.7071067]
         }}
      )
    end
  end

  defp move(state, position),
    do:
      Instance.player_moved(
        state.session_data.zone_key,
        state.session_data.entity_guid,
        position,
        nil
      )

  test "where the player who reported it was (a kilometre below the house): back at the door, once",
       ctx do
    report_doors(ctx.state, ctx.rid)
    move(ctx.state, {1446.7, -1900.0, 1437.5})
    move(ctx.state, {1446.7, -1917.0, 1437.5})

    assert_receive {:teleport_to, %{world_id: @house, position: @outside}}, 2_000
    refute_receive {:teleport_to, _}, 200
  end

  test "no house door known: the residence's entrance", ctx do
    move(ctx.state, {1446.7, -1917.0, 1437.5})
    entrance = Data.entrance(Data.residence_property()).position
    assert_receive {:teleport_to, %{world_id: @house, position: ^entrance}}, 2_000
  end

  test "the lowest interior there is (the black hole's, -1009) is not a fall", ctx do
    report_doors(ctx.state, ctx.rid)
    move(ctx.state, @inside)
    move(ctx.state, {1471.5, -1009.0, 1441.4})
    refute_receive {:teleport_to, _}, 300
  end
end
