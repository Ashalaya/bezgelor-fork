defmodule BezgelorWorld.Zone.JumpPadsZoneTest do
  @moduledoc """
  A jump pad in a zone instance: a mounted rider crossing it casts the pad's jump
  (Spell4 82606), and the cast lists its ForcedMove row for the rider, which is
  what its client jumps from. The pad is the New Player Experience's first speed
  pad given the jump's record, so the test needs only that small world.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, SpeedPads}

  @world 3460
  @speed_pad 73_461
  @jump 82_606
  @before_pad {-70.0, -873.442, -272.94214}
  @after_pad {0.0, -873.442, -272.94214}

  @rider EntityId.player(72)
  @character %{id: 72, name: "Jumper", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}

  setup do
    {:ok, _pid} = InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Jump Reef"})
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
    {:ok, zone: {@world, 1}}
  end

  test "a mounted rider crossing a jump pad is sent the jump", %{zone: zone} do
    via = Instance.via_tuple(@world, 1)
    wait_for_pads(via, 500)

    test = self()

    connection =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: @rider,
      type: :player,
      name: "Jumper",
      level: 3,
      position: @before_pad,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, @character, connection)

    mount = %{
      guid: 1_000_072,
      owner: @rider,
      spell4_id: 28_223,
      creature_id: 8_725,
      vehicle_id: 411,
      item_display_id: 0,
      display_info: 0,
      position: @before_pad,
      rotation: {0.0, 0.0, 0.0},
      faction: 167
    }

    :sys.replace_state(via, fn state ->
      state = put_in(state.player_info[@rider].mount, mount)

      pads =
        for pad <- state.speed_pads, pad.creature_id == @speed_pad do
          %{pad | spell4_id: @jump, kind: "jump_pad", radius: SpeedPads.radius(71_786)}
        end

      SpeedPads.install(state, pads)
    end)

    pid = GenServer.whereis(via)
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{:_, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)

    Instance.player_moved(zone, @rider, @after_pad, {0.0, 0.0, 0.0})

    assert_receive {:trace, ^pid, :return_from, {SupportEffects, :apply, 9},
                    {[%{unit: %{guid: @rider}, effects: [%{entry: %{spellId: @jump}}]}], actions,
                     _}},
                   3_000

    refute Enum.any?(actions, &match?({:forced_move, _, _}, &1))
    assert_receive {:sent, :server_spell_go}, 3_000
  end

  defp wait_for_pads(via, tries) do
    cond do
      :sys.get_state(via).speed_pads != [] -> :ok
      tries == 0 -> flunk("the zone indexed no pads")
      true -> Process.sleep(20) && wait_for_pads(via, tries - 1)
    end
  end
end
