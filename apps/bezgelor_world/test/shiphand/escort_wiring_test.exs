defmodule BezgelorWorld.Shiphand.EscortWiringTest do
  @moduledoc """
  The wait of Captain Hugo through the script's own entry point: `Shiphand.timer/4` (the `:escort` timer) with a script
  context built here, holding only the zone state the escort reads (its players, its creatures and the spawned guids of its
  wave). It drives the real path: the arrival at the first anchor with a wave, the hold while the wave lives, the release
  when it is dead, and the release at the timeout.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Shiphand
  alias BezgelorWorld.Zone.Creatures

  @world 3180
  @hugo_guid 1
  @player_guid 7_001
  @wave_guid 2
  @hold_ms 90_000

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # The escort's block in the Fragment Zero data: its path (the door, the points of the way, the ship) and the points
  # where a wave meets Hugo. The first wave's point is `path_1`, the point after it `path_2`.
  defp escort_config, do: BezgelorData.Instances.for_world(@world)["shiphand"]["escort"]

  defp point(i) do
    case Enum.at(escort_config()["path"], i) do
      [x, y, z] -> {x / 1, y / 1, z / 1}
      id when is_integer(id) -> wl(id)
    end
  end

  # The path index of the first wave: Hugo arrives there from leg `first_wave() - 1` and holds as leg `first_wave()`.
  defp first_wave, do: escort_config()["waves"] |> Map.keys() |> Enum.map(&String.to_integer/1) |> Enum.min()
  defp wave_tag, do: :"escort_wave_#{first_wave()}"
  defp path_1, do: point(first_wave())
  defp path_2, do: point(first_wave() + 1)

  defp creature(guid, creature_id, position, ai_state) do
    %{
      entity:
        struct(Entity,
          guid: guid,
          creature_id: creature_id,
          name: "test",
          position: position,
          rotation: {0.0, 0.0, 0.0},
          level: 6,
          faction: 466,
          health: 1_000,
          max_health: 1_000
        ),
      ai: struct(BezgelorCore.AI, state: ai_state)
    }
  end

  # Hugo at the first anchor, the player beside him, the wave's creature (if any) in the zone, and the spawned guids of its tag.
  defp ctx(state, opts) do
    hugo = creature(@hugo_guid, 68_860, Keyword.get(opts, :hugo, path_1()), :idle)
    wave = Keyword.get(opts, :wave)

    creatures =
      case wave do
        nil ->
          %{@hugo_guid => hugo}

        ai_state ->
          %{
            @hugo_guid => hugo,
            @wave_guid => creature(@wave_guid, 69_062, path_1(), ai_state)
          }
      end

    player =
      struct(Entity,
        guid: @player_guid,
        position: path_1(),
        rotation: {0.0, 0.0, 0.0},
        level: 6,
        health: 1_000,
        max_health: 1_000
      )

    zone = %{
      zone_id: @world,
      instance_id: 1,
      player_info: %{@player_guid => %{}},
      entities: %{@player_guid => player},
      zone_creatures: struct(Creatures, creatures: creatures)
    }

    spawned = if wave, do: %{wave_tag() => [@wave_guid]}, else: %{}
    Context.new(zone, :fragment_zero, nil, state, nil, spawned, Keyword.fetch!(opts, :now))
  end

  defp escort_ref, do: {:spawned, :escort}

  describe "arrival at the first anchor, on a wave leg with wait_for_waves" do
    test "the wave spawns, Hugo is stopped and not sent on, and the state holds the wave" do
      {actions, state} =
        Shiphand.timer(ctx(%{escort: %{leg: first_wave() - 1}}, now: 1_000), @world, :escort, nil)

      spawns = for {:spawn, creature_id, _pos, _opts} <- actions, do: creature_id
      assert Enum.sort(spawns) == [69_062, 69_064]
      assert {:stop, escort_ref()} in actions
      refute Enum.any?(actions, &match?({:move_to, _, _, _}, &1))

      leg = first_wave()
      tag = wave_tag()
      assert %{leg: ^leg, hold: %{tag: ^tag, since: 1_000}} = state.escort
    end
  end

  describe "the next tick" do
    test "with a living wave guid in spawned, the action is stop, and the hold stays" do
      state = %{escort: %{leg: first_wave(), hold: %{tag: wave_tag(), since: 1_000}}}

      {actions, new_state} =
        Shiphand.timer(ctx(state, wave: :idle, now: 2_000), @world, :escort, nil)

      assert {:stop, escort_ref()} in actions
      refute Enum.any?(actions, &match?({:move_to, _, _, _}, &1))
      tag = wave_tag()
      assert %{hold: %{tag: ^tag}} = new_state.escort
    end

    test "with the wave dead, Hugo walks on to path[next+1] and the hold is gone" do
      state = %{escort: %{leg: first_wave(), hold: %{tag: wave_tag(), since: 1_000}}}

      {actions, new_state} =
        Shiphand.timer(ctx(state, wave: :dead, now: 2_000), @world, :escort, nil)

      assert {:move_to, escort_ref(), path_2(), 7.0} in actions
      refute Map.has_key?(new_state.escort, :hold)
    end

    test "past wave_wait_max_ms with the wave still alive, Hugo walks on and the hold is gone" do
      state = %{escort: %{leg: first_wave(), hold: %{tag: wave_tag(), since: 1_000}}}

      {actions, new_state} =
        Shiphand.timer(ctx(state, wave: :idle, now: 1_000 + @hold_ms), @world, :escort, nil)

      assert {:move_to, escort_ref(), path_2(), 7.0} in actions
      refute Map.has_key?(new_state.escort, :hold)
    end
  end
end
