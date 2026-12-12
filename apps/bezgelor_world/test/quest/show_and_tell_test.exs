defmodule BezgelorWorld.Quest.ShowAndTellTest do
  @moduledoc """
  GitHub #1585: "Show and Tell" (4766, Galeras). Its fourth step, "Return the Captive Honeysting Buzzbing to Mesmer
  Radu at his camp" (QuestObjective 7525, an ActivateEntity whose TargetGroup 6360 is Radu's personal unit 22274),
  had no completion on the live server: the captive (Creature2 18400) has no spawn or summon in our data, and no
  player's client sent an activation of Radu at that step (production, read only: 13 characters at that step, none
  past it, 0 completions). Coming to Radu while that step is the open one now counts (designed,
  docs/design/designed-values.md, Quests; switch `show_and_tell_stand_in`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ZoneAbilities}

  @quest 4766
  # Mesmer Radu's personal unit 22274 (designed spawn, world 51) and a spot 15 m away, out of his reach.
  @radu {4555.92, -856.825, -2265.439}
  @outside {4555.92, -856.825, -2250.439}
  # The marker of the last step (WorldLocation2 12971).
  @marker {4552.92, -856.92, -2265.44}
  # The Captured Crimson Airman (17621) at the Crash Site (report 2251 stood 2 m from him), and a spot 60 m away.
  @at_airman {4553.1, -857.8, -2256.9}
  @away {4615.0, -850.0, -2270.0}
  # The threats (26718-26721) and the one that frightens him, Threaten With Buzzbing (26720).
  @buzzbing 26_720
  @gronyx 26_721

  setup do
    id = 76_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 861_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "coming to Radu with the buzzbing caught returns it", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)

    assert eventually(fn -> Enum.take(objectives(id) || [], 4) == [1, 1, 1, 1] end, 3_000),
           inspect(objectives(id))
  end

  # The last step, "Listen to Radu" (7551), is a place step at its marker WorldLocation2 12971, 3 m west of Radu.
  test "after the return, listening to Radu at his marker finishes the steps", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)

    assert eventually(fn -> Enum.take(objectives(id) || [], 4) == [1, 1, 1, 1] end, 3_000),
           inspect(objectives(id))

    Instance.player_moved(zone, guid, @marker, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  # The first step speaks to the same unit (TalkTo 6637): walking past Radu does not do it.
  test "walking past Radu at the first step counts nothing", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0, 0, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)
    Process.sleep(1_000)
    assert objectives(id) == [0, 0, 0, 0, 0]
  end

  test "coming to Radu before the buzzbing is caught does not return it", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 0, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)
    Process.sleep(1_000)
    assert Enum.at(objectives(id), 3) == 0
  end

  test "the switch takes it out", %{id: id, zone: zone} do
    Application.put_env(:bezgelor_world, :show_and_tell_stand_in, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :show_and_tell_stand_in) end)
    guid = at(zone, id, [1, 1, 1, 0, 0])
    Instance.player_moved(zone, guid, @radu, nil)
    Process.sleep(1_000)
    assert Enum.at(objectives(id), 3) == 0
  end

  describe "the illusions (objective 6583, action bar 138)" do
    test "the bar shows near the airman while the step is open, and hides when the player leaves",
         %{
           id: id,
           zone: zone
         } do
      guid = at_step(zone, id, [1, 0, 0, 0, 0], @away)
      Instance.player_moved(zone, guid, @at_airman, nil)
      assert {0, 138, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))

      Instance.player_moved(zone, guid, @away, nil)
      assert {0, 0, 0} = bits(await_packet(:server_show_action_bar, 3_000))
    end

    test "no bar away from the airman, or when the step is not the open one", %{
      id: id,
      zone: zone
    } do
      _guid = at_step(zone, id, [1, 0, 0, 0, 0], @away)
      refute_bar()
    end

    test "no bar at the airman once the step is done", %{id: id, zone: zone} do
      _guid = at_step(zone, id, [1, 1, 0, 0, 0], @at_airman)
      refute_bar()
    end

    test "the buzzbing threat at the airman does the step", %{id: id, zone: zone} do
      guid = at_step(zone, id, [1, 0, 0, 0, 0], @at_airman)

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @buzzbing,
        target_id: 0,
        client_cast_id: 1
      })

      assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0] end, 3_000),
             inspect(objectives(id))
    end

    test "another threat at the airman counts nothing", %{id: id, zone: zone} do
      guid = at_step(zone, id, [1, 0, 0, 0, 0], @at_airman)
      [airman] = creatures_of(zone, 17_621, @at_airman, 30.0)

      Instance.cast_spell(zone, guid, %{
        spell4_id: @gronyx,
        target_id: airman.entity.guid,
        client_cast_id: 2
      })

      Process.sleep(1_000)
      assert objectives(id) == [1, 0, 0, 0, 0]
    end

    test "the step's bar is hidden once the buzzbing has done it", %{id: id, zone: zone} do
      guid = at_step(zone, id, [1, 0, 0, 0, 0], @at_airman)
      assert {0, 138, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @buzzbing,
        target_id: 0,
        client_cast_id: 3
      })

      assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0] end, 3_000),
             inspect(objectives(id))

      Instance.player_moved(zone, guid, @at_airman, nil)
      assert {0, 0, 0} = bits(await_packet(:server_show_action_bar, 3_000))
    end

    test "the switch takes the bar and the credit out", %{id: id, zone: zone} do
      # The zone-ability links read their switches when loaded and are kept in a persistent term
      # (as in bonfire_effigies_test and fire_brigade_test), so the switch is set before a fresh load.
      Application.put_env(:bezgelor_world, :show_and_tell_illusions, false)
      :persistent_term.erase({ZoneAbilities, :data})

      on_exit(fn ->
        Application.delete_env(:bezgelor_world, :show_and_tell_illusions)
        :persistent_term.erase({ZoneAbilities, :data})
      end)

      guid = at_step(zone, id, [1, 0, 0, 0, 0], @at_airman)
      refute_bar()

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @buzzbing,
        target_id: 0,
        client_cast_id: 4
      })

      Process.sleep(1_000)
      assert objectives(id) == [1, 0, 0, 0, 0]
      assert ZoneAbilities.with_designed(ZoneAbilities.parse(nil)).links[6_583] == nil
    end
  end

    test "pressing the buzzbing button on the shown bar does the step", %{id: id, zone: zone} do
      guid = at_step(zone, id, [1, 0, 0, 0, 0], @at_airman)
      assert {0, 138, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))

      # Slot 0 (the bar's ShortcutSet) shows set 138; button 2 is Threaten With Buzzbing (26720, shortcut type 6).
      assert :cast ==
               Instance.bar_button(zone, guid, %{
                 set: 0,
                 index: 2,
                 target: 0,
                 position: nil,
                 client_cast_id: 5
               })

      assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0] end, 3_000), inspect(objectives(id))
    end

    test "abandoning the quest hides the bar at once", %{id: id, zone: zone} do
      guid = at_step(zone, id, [1, 0, 0, 0, 0], @at_airman)
      assert {0, 138, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))
      Instance.quest_abandon(zone, guid, @quest)
      assert {0, 0, 0} = bits(await_packet(:server_show_action_bar, 3_000))
    end

  defp at_step(zone, id, progress, position) do
    MemoryStore.save_quest(id, quest(progress))
    guid = enter(zone, connection(), id: id, position: @away, character: [level: 15])
    Instance.player_moved(zone, guid, position, nil)
    guid
  end

  defp quest(progress), do: %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}

  defp refute_bar do
    receive do
      {:sent, :server_show_action_bar, data, _} ->
        flunk("unexpected action bar: #{inspect(bits(data))}")
    after
      500 -> :ok
    end
  end

  defp bits(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
    {set, id, unit}
  end

  defp at(zone, id, progress) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @outside, character: [level: 15])
    Instance.player_moved(zone, guid, @outside, nil)
    guid
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
